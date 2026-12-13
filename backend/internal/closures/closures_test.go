package closures

import (
	"context"
	"errors"
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

const slug = "magelang-sleman"

func newStore(t *testing.T) (*Store, *time.Time) {
	t.Helper()
	regions, err := region.Load("../testdata")
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "c.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	for _, id := range []string{"dev-a", "dev-b", "dev-c"} {
		if _, err := db.Exec(`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, 0, 0)`,
			id, []byte(id)); err != nil {
			t.Fatal(err)
		}
	}
	now := time.Unix(1_800_000_000, 0)
	s := NewStore(db, regions)
	s.Now = func() time.Time { return now }
	return s, &now
}

func mustDelta(t *testing.T, s *Store, cursor int64) *Delta {
	t.Helper()
	d, err := s.Changes(context.Background(), slug, cursor)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func TestClosureLifecycle(t *testing.T) {
	s, _ := newStore(t)
	ctx := context.Background()

	first, err := s.Report(ctx, slug, "dev-a", -7.6, 110.4, "landslide")
	if err != nil || first.State != "pending" || first.Confirmations != 1 {
		t.Fatalf("first report: %+v %v", first, err)
	}
	shown := mustDelta(t, s, 0)
	if shown == nil || len(shown.Items) != 1 || shown.Items[0].State != "pending" {
		t.Fatalf("one report must show at once: %+v", shown)
	}

	second, err := s.Report(ctx, slug, "dev-b", -7.60018, 110.4, "landslide")
	if err != nil || second.ID != first.ID || second.State != "active" || second.Confirmations != 2 {
		t.Fatalf("second report: %+v %v", second, err)
	}
	full := mustDelta(t, s, 0)
	if full == nil || !full.Reset || len(full.Items) != 1 || full.Items[0].Lat != -7.6 || full.Cursor == 0 {
		t.Fatalf("full list: %+v", full)
	}
	if d := mustDelta(t, s, full.Cursor); d != nil {
		t.Fatalf("no change after cursor: %+v", d)
	}

	again, _ := s.Report(ctx, slug, "dev-a", -7.6, 110.4, "landslide")
	if again.Confirmations != 2 {
		t.Fatalf("duplicate device counted: %+v", again)
	}
	other, _ := s.Report(ctx, slug, "dev-c", -7.6, 110.4, "flood")
	if other.ID == first.ID {
		t.Fatal("a different kind must not merge")
	}

	before := mustDelta(t, s, full.Cursor)
	if c, _ := s.Vote(ctx, slug, first.ID, "dev-a", false); c.State != "active" || c.Confirmations != 1 || c.Clears != 1 {
		t.Fatalf("one open vote removed it: %+v", c)
	}
	after := mustDelta(t, s, before.Cursor)
	if after == nil || len(after.Items) != 1 || after.Items[0].Clears != 1 {
		t.Fatalf("new vote counts must reach other devices: %+v", after)
	}
	if c, _ := s.Vote(ctx, slug, first.ID, "dev-c", false); c.State != "open" {
		t.Fatalf("two open votes must remove it: %+v", c)
	}
	d := mustDelta(t, s, after.Cursor)
	if d == nil || d.Reset || len(d.Removed) != 1 || d.Removed[0] != first.ID || len(d.Items) != 0 {
		t.Fatalf("removal delta: %+v", d)
	}
	if _, err := s.Vote(ctx, slug, first.ID, "dev-b", true); !errors.Is(err, ErrNotFound) {
		t.Fatalf("vote on removed closure: %v", err)
	}
}

func TestClosureExpiryAndPurge(t *testing.T) {
	s, now := newStore(t)
	ctx := context.Background()
	c, _ := s.Report(ctx, slug, "dev-a", -7.7, 110.3, "blocked")
	s.Report(ctx, slug, "dev-b", -7.7, 110.3, "blocked")
	start := mustDelta(t, s, 0)

	*now = now.Add(ActiveTTL + time.Minute)
	d := mustDelta(t, s, start.Cursor)
	if d == nil || len(d.Removed) != 1 || d.Removed[0] != c.ID {
		t.Fatalf("expiry delta: %+v", d)
	}

	*now = now.Add(Retain + time.Hour)
	d = mustDelta(t, s, start.Cursor)
	if d == nil || !d.Reset || len(d.Items) != 0 {
		t.Fatalf("old cursor after purge: %+v", d)
	}
	if again := mustDelta(t, s, d.Cursor); again != nil {
		t.Fatalf("cursor from reset must be current: %+v", again)
	}
	var votes int
	s.db.QueryRow(`SELECT COUNT(*) FROM road_closure_votes`).Scan(&votes)
	if votes != 0 {
		t.Fatalf("votes of purged closures must be deleted, %d left", votes)
	}
}

func TestPendingExpires(t *testing.T) {
	s, now := newStore(t)
	ctx := context.Background()
	first, _ := s.Report(ctx, slug, "dev-a", -7.7, 110.3, "flood")
	*now = now.Add(PendingTTL + time.Minute)
	second, _ := s.Report(ctx, slug, "dev-b", -7.7, 110.3, "flood")
	if second.ID == first.ID || second.State != "pending" {
		t.Fatalf("expired pending report must not be confirmed: %+v", second)
	}
}

func TestReportAnywhereInIndonesia(t *testing.T) {
	s, _ := newStore(t)
	for _, p := range [][2]float64{{-6.2, 106.8}, {5.55, 95.32}, {-2.53, 140.7}} {
		if _, err := s.Report(context.Background(), slug, "dev-a", p[0], p[1], "flood"); err != nil {
			t.Errorf("report at %v: %v", p, err)
		}
	}
}

func TestClosureValidation(t *testing.T) {
	s, _ := newStore(t)
	ctx := context.Background()
	cases := []struct {
		slug, kind string
		lat, lng   float64
		want       error
	}{
		{slug, "meteor", -7.6, 110.4, ErrInvalid},
		{slug, "blocked", 35.6, 139.7, ErrInvalid},
		{"nowhere", "blocked", -7.6, 110.4, ErrNotFound},
	}
	for _, c := range cases {
		if _, err := s.Report(ctx, c.slug, "dev-a", c.lat, c.lng, c.kind); !errors.Is(err, c.want) {
			t.Errorf("Report(%s, %s, %v, %v) = %v, want %v", c.slug, c.kind, c.lat, c.lng, err, c.want)
		}
	}
	if _, err := s.Vote(ctx, slug, "missing", "dev-a", true); !errors.Is(err, ErrNotFound) {
		t.Errorf("vote on missing closure: %v", err)
	}
	if _, err := s.Changes(ctx, "nowhere", 0); !errors.Is(err, ErrNotFound) {
		t.Errorf("changes for unknown region: %v", err)
	}
}
