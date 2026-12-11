package controllers

import (
	"context"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/seal"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func TestJoinIsLimitedPerGroupAcrossDevicesAndIPs(t *testing.T) {
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "g.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	sl, _ := seal.New(make([]byte, 32))
	h := Groups{
		Svc: groups.NewService(db, sl), Log: slog.New(slog.DiscardHandler),
		JoinLimit:    ratelimit.New(100, time.Minute),
		JoinIPLim:    ratelimit.New(100, time.Minute),
		JoinGroupLim: ratelimit.New(3, time.Minute),
	}
	join := func(device, ip, group string) int {
		body := `{"group_id":"` + group + `","code":"AAAAAA"}`
		req := httptest.NewRequest(http.MethodPost, "/api/groups/join", strings.NewReader(body))
		req.RemoteAddr = ip + ":1234"
		req = req.WithContext(auth.WithDevice(req.Context(), device))
		rec := httptest.NewRecorder()
		h.Join(rec, req)
		return rec.Code
	}

	for i, ip := range []string{"10.0.0.1", "10.0.0.2", "10.0.0.3"} {
		if code := join("dev"+ip, ip, "somegroup01"); code != http.StatusForbidden {
			t.Fatalf("attempt %d: %d, want 403", i, code)
		}
	}
	if code := join("devfresh", "10.0.0.9", "somegroup01"); code != http.StatusTooManyRequests {
		t.Fatalf("4th attempt on one group from a new device and IP: %d, want 429", code)
	}
	if code := join("devfresh", "10.0.0.9", "othergroup1"); code != http.StatusForbidden {
		t.Fatalf("another group must not be affected: %d", code)
	}
}
