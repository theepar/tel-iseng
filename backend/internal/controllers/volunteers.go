package controllers

import (
	"errors"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Volunteers struct {
	Pins       map[string]string
	PinLimit   *ratelimit.Limiter
	TrustProxy bool
}

func (c Volunteers) Verify(w http.ResponseWriter, r *http.Request) {
	if ok, retry := c.PinLimit.Allow(httpx.ClientIP(r, c.TrustProxy)); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
		httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
		return
	}
	var req struct {
		Slug string `json:"slug"`
		PIN  string `json:"pin"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		var mbe *http.MaxBytesError
		if errors.As(err, &mbe) {
			httpx.Error(w, http.StatusRequestEntityTooLarge, "too_large", "")
			return
		}
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	hash, ok := c.Pins[req.Slug]
	valid := ok && req.PIN != "" && auth.VerifyPIN(hash, req.PIN)
	httpx.JSON(w, http.StatusOK, map[string]bool{"ok": valid})
}
