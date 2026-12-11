package controllers

import (
	"context"
	"database/sql"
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

func newGroupsHandler(t *testing.T) (*Groups, *groups.Service, *sql.DB) {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "g.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	sl, _ := seal.New(make([]byte, 32))
	svc := groups.NewService(db, sl)
	return &Groups{Svc: svc, Log: slog.New(slog.DiscardHandler)}, svc, db
}

func addDevice(t *testing.T, db *sql.DB, id string) {
	t.Helper()
	if _, err := db.Exec(`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, 0, 0)`,
		id, []byte(id)); err != nil {
		t.Fatal(err)
	}
}

func TestJoinLimiterCountsOnlyFailedAttempts(t *testing.T) {
	h, svc, db := newGroupsHandler(t)
	h.JoinGroupLim = ratelimit.New(3, time.Minute)
	addDevice(t, db, "devowner01")
	g, err := svc.Create(context.Background(), "devowner01", "Keluarga", "")
	if err != nil {
		t.Fatal(err)
	}
	inv, err := svc.Invite(context.Background(), "devowner01", g.ID)
	if err != nil {
		t.Fatal(err)
	}
	join := func(device, code string) int {
		body := `{"group_id":"` + g.ID + `","code":"` + code + `"}`
		req := httptest.NewRequest(http.MethodPost, "/api/groups/join", strings.NewReader(body))
		req = req.WithContext(auth.WithDevice(req.Context(), device))
		rec := httptest.NewRecorder()
		h.Join(rec, req)
		return rec.Code
	}

	for i := range 6 {
		dev := "devjoiner" + string(rune('a'+i))
		addDevice(t, db, dev)
		if code := join(dev, inv.Code); code != http.StatusOK {
			t.Fatalf("valid join %d must not use up the group budget: %d", i, code)
		}
	}
	for i := range 3 {
		if code := join("devattack"+string(rune('a'+i)), "AAAAAA"); code != http.StatusForbidden {
			t.Fatalf("wrong code %d: %d, want 403", i, code)
		}
	}
	if code := join("devattackz", "AAAAAA"); code != http.StatusTooManyRequests {
		t.Fatalf("4th wrong code: %d, want 429", code)
	}
}

func TestGroupSettingChangesAreRateLimited(t *testing.T) {
	h, svc, db := newGroupsHandler(t)
	h.ChangeDeviceLim = ratelimit.New(8, time.Minute)
	h.ChangeGroupLim = ratelimit.New(3, time.Minute)
	ctx := context.Background()
	addDevice(t, db, "devowner01")
	addDevice(t, db, "devother01")
	g, err := svc.Create(ctx, "devowner01", "Keluarga", "")
	if err != nil {
		t.Fatal(err)
	}
	other, err := svc.Create(ctx, "devowner01", "Lain", "")
	if err != nil {
		t.Fatal(err)
	}
	call := func(device, group string, handler http.HandlerFunc, body string) int {
		req := httptest.NewRequest(http.MethodPut, "/x", strings.NewReader(body))
		req.SetPathValue("id", group)
		req = req.WithContext(auth.WithDevice(req.Context(), device))
		rec := httptest.NewRecorder()
		handler(rec, req)
		return rec.Code
	}
	events := func(group string) int {
		list, err := svc.Events(ctx, "devowner01", group, 0)
		if err != nil {
			t.Fatal(err)
		}
		return len(list)
	}

	toggles := []string{`{"enabled":false}`, `{"enabled":true}`, `{"enabled":false}`}
	for i, body := range toggles {
		if code := call("devowner01", g.ID, h.SetInvites, body); code != http.StatusOK {
			t.Fatalf("toggle %d: %d", i, code)
		}
	}
	before := events(g.ID)
	if code := call("devowner01", g.ID, h.SetInvites, `{"enabled":true}`); code != http.StatusTooManyRequests {
		t.Fatalf("4th toggle in one group: %d, want 429", code)
	}
	if code := call("devowner01", g.ID, h.Rename, `{"display_name":"Baru"}`); code != http.StatusTooManyRequests {
		t.Fatalf("rename shares the group budget: %d, want 429", code)
	}
	if code := call("devowner01", g.ID, h.SetCode, `{"mode":"fixed","code":"ABC234"}`); code != http.StatusTooManyRequests {
		t.Fatalf("set code shares the group budget: %d, want 429", code)
	}
	if events(g.ID) != before {
		t.Fatal("a rejected change must not write an event")
	}

	if code := call("devowner01", other.ID, h.Rename, `{"display_name":"Baru"}`); code != http.StatusNoContent {
		t.Fatalf("another group is not affected: %d", code)
	}
	if code := call("devowner01", other.ID, h.Rename, `{"display_name":"Baru2"}`); code != http.StatusNoContent {
		t.Fatalf("8th attempt of the device: %d", code)
	}
	if code := call("devowner01", other.ID, h.Rename, `{"display_name":"Baru3"}`); code != http.StatusTooManyRequests {
		t.Fatalf("device budget of 8 is used up: %d, want 429", code)
	}

	h.ChangeGroupLim = ratelimit.New(3, time.Minute)
	h.ChangeDeviceLim = ratelimit.New(50, time.Minute)
	for range 10 {
		call("devother01", g.ID, h.SetInvites, `{"enabled":true}`)
	}
	if code := call("devowner01", g.ID, h.SetInvites, `{"enabled":true}`); code != http.StatusOK {
		t.Fatalf("an outsider must not burn the group budget of a member: %d", code)
	}
}
