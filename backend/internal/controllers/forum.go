package controllers

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Forums struct {
	Store *forum.Store
	Log   *slog.Logger

	PostDeviceLimit *ratelimit.Limiter
	PostIPLimit     *ratelimit.Limiter
	PostIPDayLimit  *ratelimit.Limiter
	PresenceLimit   *ratelimit.Limiter
	ConnectLimit    *ratelimit.Limiter
	Sockets         *SocketGuard
	PingEvery       time.Duration
	TrustProxy      httpx.Proxies
}

type forumPost struct {
	ClientID    string `json:"client_id"`
	DisplayName string `json:"display_name"`
	Text        string `json:"text"`
	ReplyTo     int64  `json:"reply_to"`
}

type forumName struct {
	DisplayName string `json:"display_name"`
}

type forumPresence struct {
	DisplayName string   `json:"display_name"`
	Lat         *float64 `json:"lat"`
	Lng         *float64 `json:"lng"`
	Share       bool     `json:"share"`
}

func (c Forums) Index(w http.ResponseWriter, r *http.Request) {
	cursor, ok := parseCursor(r.URL.Query().Get("since"))
	if !ok {
		httpx.Error(w, http.StatusBadRequest, "bad_cursor", "")
		return
	}
	d, err := c.Store.Changes(r.Context(), r.PathValue("slug"), cursor)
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
		ClientID: body.ClientID, DisplayName: body.DisplayName, Text: body.Text, ReplyTo: body.ReplyTo,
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

func (c Forums) Members(w http.ResponseWriter, r *http.Request) {
	members, err := c.Store.Members(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, members)
}

func (c Forums) Presence(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !allowLimits(w, r, c.TrustProxy, c.PresenceLimit, nil, device) {
		return
	}
	var body forumPresence
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	var err error
	switch {
	case !body.Share:
		err = c.Store.ClearPresence(r.Context(), device, r.PathValue("id"))
	case body.Lat == nil || body.Lng == nil:
		err = forum.ErrBadMessage
	default:
		err = c.Store.SetPresence(r.Context(), device, r.PathValue("id"), body.DisplayName, *body.Lat, *body.Lng)
	}
	if err != nil {
		c.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (c Forums) Rename(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !allowLimits(w, r, c.TrustProxy, c.PresenceLimit, c.PostIPLimit, device) {
		return
	}
	var body forumName
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	if err := c.Store.Rename(r.Context(), device, body.DisplayName); err != nil {
		c.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (c Forums) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, forum.ErrNotFound), errors.Is(err, forum.ErrRegionNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, forum.ErrBadMessage):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, forum.ErrClosed):
		httpx.Error(w, http.StatusConflict, err.Error(), "")
	case errors.Is(err, forum.ErrDuplicateText):
		httpx.Error(w, http.StatusTooManyRequests, err.Error(), "")
	default:
		c.Log.Error("forum", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}

func allowLimits(w http.ResponseWriter, r *http.Request, trustProxy httpx.Proxies, device, ip *ratelimit.Limiter, deviceID string) bool {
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
