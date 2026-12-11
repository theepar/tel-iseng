package controllers

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Closures struct {
	Store       *closures.Store
	Log         *slog.Logger
	DeviceLimit *ratelimit.Limiter
	IPLimit     *ratelimit.Limiter
	TrustProxy  bool
}

type closureReport struct {
	Lat  float64 `json:"lat"`
	Lng  float64 `json:"lng"`
	Kind string  `json:"kind"`
}

type closureVote struct {
	Blocked *bool `json:"blocked"`
}

// Index returns closure changes after ?since=<cursor>, or 204 when none.
func (c Closures) Index(w http.ResponseWriter, r *http.Request) {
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

func (c Closures) Report(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !c.allow(w, r, device) {
		return
	}
	var body closureReport
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	cl, err := c.Store.Report(r.Context(), r.PathValue("slug"), device, body.Lat, body.Lng, body.Kind)
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, cl)
}

func (c Closures) Vote(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !c.allow(w, r, device) {
		return
	}
	var body closureVote
	if err := httpx.Decode(r, &body); err != nil || body.Blocked == nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", "blocked is required")
		return
	}
	cl, err := c.Store.Vote(r.Context(), r.PathValue("slug"), r.PathValue("closure"), device, *body.Blocked)
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, cl)
}

func (c Closures) allow(w http.ResponseWriter, r *http.Request, device string) bool {
	for _, lim := range []struct {
		l   *ratelimit.Limiter
		key string
	}{{c.DeviceLimit, device}, {c.IPLimit, httpx.ClientIP(r, c.TrustProxy)}} {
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

func (c Closures) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, closures.ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, closures.ErrInvalid):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	default:
		c.Log.Error("closures", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}

func parseCursor(raw string) (int64, bool) {
	if raw == "" {
		return 0, true
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	return n, err == nil && n >= 0
}
