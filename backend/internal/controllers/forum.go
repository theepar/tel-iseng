package controllers

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

// Forums serves the public forums. Reads are public and unsigned. Writes need
// a signed request from a registered device.
type Forums struct {
	Store *forum.Store
	Log   *slog.Logger
	// Identify reads the signature of an optional signed GET, only to set the
	// "mine" flag. A missing or bad signature is not an error on a public read.
	Identify func(r *http.Request) (string, error)

	CreateDeviceLimit *ratelimit.Limiter
	CreateIPLimit     *ratelimit.Limiter
	PostDeviceLimit   *ratelimit.Limiter
	PostIPLimit       *ratelimit.Limiter
	PostIPDayLimit    *ratelimit.Limiter
	TrustProxy        bool
}

type forumCreate struct {
	Title       string  `json:"title"`
	Lat         float64 `json:"lat"`
	Lng         float64 `json:"lng"`
	Description string  `json:"description"`
	Address     string  `json:"address"`
	RequestID   string  `json:"request_id"`
}

type forumPost struct {
	ClientID    string `json:"client_id"`
	DisplayName string `json:"display_name"`
	Text        string `json:"text"`
}

// Index returns forum changes after ?since=<cursor>, or 204 when none.
func (c Forums) Index(w http.ResponseWriter, r *http.Request) {
	cursor, ok := parseCursor(r.URL.Query().Get("since"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "bad_cursor", "")
		return
	}
	var device string
	if c.Identify != nil && r.Header.Get(auth.HeaderSignature) != "" {
		device, _ = c.Identify(r)
	}
	d, err := c.Store.Changes(r.Context(), r.PathValue("slug"), cursor, device)
	if err != nil {
		c.fail(w, err)
		return
	}
	if d == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	httpx.JSON(w, http.StatusOK, d)
}

func (c Forums) Create(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !allowLimits(w, r, c.TrustProxy, c.CreateDeviceLimit, c.CreateIPLimit, device) {
		return
	}
	var body forumCreate
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	f, err := c.Store.Create(r.Context(), r.PathValue("slug"), device, forum.NewForum{
		Title: body.Title, Description: body.Description, Address: body.Address,
		RequestID: body.RequestID, Lat: body.Lat, Lng: body.Lng,
	})
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, f)
}

func (c Forums) Close(w http.ResponseWriter, r *http.Request) {
	f, err := c.Store.Close(r.Context(), r.PathValue("id"), auth.DeviceFrom(r.Context()))
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, f)
}

// Messages lists messages after ?after=<message id>, at most ?limit=.
func (c Forums) Messages(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	after, ok := parseCursor(q.Get("after"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "bad_cursor", "")
		return
	}
	limit := forum.DefaultPage
	if raw := q.Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 {
			httpx.Error(w, http.StatusBadRequest, "bad_limit", "")
			return
		}
		limit = min(n, forum.MaxPage)
	}
	page, err := c.Store.Messages(r.Context(), r.PathValue("id"), after, limit)
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, page)
}

func (c Forums) Post(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !allowLimits(w, r, c.TrustProxy, c.PostDeviceLimit, c.PostIPLimit, device) ||
		!allowLimits(w, r, c.TrustProxy, nil, c.PostIPDayLimit, device) {
		return
	}
	var body forumPost
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	m, err := c.Store.Post(r.Context(), device, r.PathValue("id"), forum.NewMessage{
		ClientID: body.ClientID, DisplayName: body.DisplayName, Text: body.Text,
	})
	if err != nil {
		if errors.Is(err, forum.ErrDuplicateText) {
			w.Header().Set("Retry-After", strconv.Itoa(int(forum.SameTextWindow.Seconds())))
		}
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, m)
}

func (c Forums) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, forum.ErrNotFound), errors.Is(err, forum.ErrRegionNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, forum.ErrForbidden):
		httpx.Error(w, http.StatusForbidden, err.Error(), "")
	case errors.Is(err, forum.ErrInvalid), errors.Is(err, forum.ErrOutOfRegion), errors.Is(err, forum.ErrBadMessage):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, forum.ErrClosed), errors.Is(err, forum.ErrDeviceLimit), errors.Is(err, forum.ErrRegionFull):
		httpx.Error(w, http.StatusConflict, err.Error(), "")
	case errors.Is(err, forum.ErrDuplicateText):
		httpx.Error(w, http.StatusTooManyRequests, err.Error(), "")
	default:
		c.Log.Error("forum", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}

// allowLimits applies a per-device and a per-IP limit and answers 429 when
// either is used up. A nil limiter is skipped.
func allowLimits(w http.ResponseWriter, r *http.Request, trustProxy bool, device, ip *ratelimit.Limiter, deviceID string) bool {
	for _, lim := range []struct {
		l   *ratelimit.Limiter
		key string
	}{{device, deviceID}, {ip, httpx.ClientIP(r, trustProxy)}} {
		if lim.l == nil {
			continue
		}
		if ok, retry := lim.l.Allow(lim.key); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
			return false
		}
	}
	return true
}
