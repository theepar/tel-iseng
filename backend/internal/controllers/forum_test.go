package controllers

import (
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

func TestForumPostHasDailyQuotaPerIP(t *testing.T) {
	c := Forums{
		Log:            slog.New(slog.DiscardHandler),
		PostIPLimit:    ratelimit.New(100, time.Minute),
		PostIPDayLimit: ratelimit.New(3, 24*time.Hour),
	}
	post := func(device, ip string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/api/forums/x/messages", strings.NewReader("{"))
		req.RemoteAddr = ip + ":1234"
		req = req.WithContext(auth.WithDevice(req.Context(), device))
		rec := httptest.NewRecorder()
		c.Post(rec, req)
		return rec
	}
	for i := range 3 {
		if rec := post("dev"+string(rune('a'+i)), "10.0.0.1"); rec.Code != http.StatusBadRequest {
			t.Fatalf("attempt %d must pass the quota and fail on the body: %d", i, rec.Code)
		}
	}
	rec := post("devfresh", "10.0.0.1")
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") == "" {
		t.Fatalf("4th post from one IP in a day: %d, Retry-After %q", rec.Code, rec.Header().Get("Retry-After"))
	}
	if rec := post("devfresh", "10.0.0.2"); rec.Code != http.StatusBadRequest {
		t.Fatalf("another IP is not affected: %d", rec.Code)
	}
}
