package closures

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

const slug = "magelang-sleman"

const daySeconds = int64(24 * time.Hour / time.Second)

var fixtureDevices = []string{"dev-a", "dev-b", "dev-c", "dev-d", "dev-e", "dev-f", "dev-g", "dev-h"}

func loadRegions(t *testing.T, extra ...string) *region.Store {
	t.Helper()
	if len(extra) == 0 {
		regions, err := region.Load("../testdata")
		if err != nil {
			t.Fatal(err)
		}
		return regions
	}
	dir := t.TempDir()
	src := filepath.Join("..", "testdata", "regions", slug)
	files, err := os.ReadDir(src)
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range append([]string{slug}, extra...) {
		dst := filepath.Join(dir, "regions", name)
		if err := os.MkdirAll(dst, 0o755); err != nil {
			t.Fatal(err)
		}
		for _, f := range files {
			b, err := os.ReadFile(filepath.Join(src, f.Name()))
			if err != nil {
				t.Fatal(err)
			}
			if f.Name() == "region.json" {
				b = bytes.ReplaceAll(b, []byte(slug), []byte(name))
			}
			if err := os.WriteFile(filepath.Join(dst, f.Name()), b, 0o644); err != nil {
				t.Fatal(err)
			}
		}
	}
	regions, err := region.Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	return regions
}

func newStore(t *testing.T, extraRegions ...string) (*Store, *time.Time) {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "c.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	for _, id := range fixtureDevices {
		if _, err := db.Exec(`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, 0, 0)`,
			id, []byte(id)); err != nil {
			t.Fatal(err)
		}
	}
	now := time.Unix(1_800_000_000, 0)
	s := NewStore(db, loadRegions(t, extraRegions...))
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

func mustReport(t *testing.T, s *Store, device string, lat, lng float64, kind string) *Closure {
	t.Helper()
	c, err := s.Report(context.Background(), slug, device, lat, lng, kind)
	if err != nil {
		t.Fatalf("report by %s: %v", device, err)
	}
	return c
}

func mustVote(t *testing.T, s *Store, id, device string, blocked bool) *Closure {
	t.Helper()
	c, err := s.Vote(context.Background(), slug, id, device, blocked)
	if err != nil {
		t.Fatalf("vote by %s: %v", device, err)
	}
	return c
}

func insertMany(t *testing.T, s *Store, n int, state string, created, expires int64) {
	t.Helper()
	tx, err := s.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	stmt, err := tx.Prepare(`INSERT INTO road_closures (id, region_slug, kind, lat, lng, state, seq, created_at, updated_at, expires_at)
		VALUES (?, ?, 'flood', ?, 110.0, ?, ?, ?, ?, ?)`)
	if err != nil {
		t.Fatal(err)
	}
	defer stmt.Close()
	for i := 1; i <= n; i++ {
		if _, err := stmt.Exec(fmt.Sprintf("bulk-%04d", i), slug, -7.0-float64(i)*0.0005, state, i, created, created, expires); err != nil {
			t.Fatal(err)
		}
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
}

func TestReportIsVisibleAtOnce(t *testing.T) {
	s, now := newStore(t)
	created := now.Unix()

	c := mustReport(t, s, "dev-a", -7.6, 110.4, "landslide")
	if c.State != "pending" || c.Level != 1 || c.Confirmations != 1 || c.Clears != 0 ||
		c.CreatedAt != created || c.UpdatedAt != created || c.ExpiresAt != created+daySeconds {
		t.Fatalf("first report: %+v", c)
	}
	d := mustDelta(t, s, 0)
	if d == nil || !d.Reset || len(d.Items) != 1 || d.Cursor == 0 || len(d.Removed) != 0 {
		t.Fatalf("a single report must be listed at once: %+v", d)
	}
	if got := d.Items[0]; got.ID != c.ID || got.Lat != -7.6 || got.Lng != 110.4 || got.Level != 1 || got.Kind != "landslide" {
		t.Fatalf("listed closure: %+v", got)
	}
	if again := mustDelta(t, s, d.Cursor); again != nil {
		t.Fatalf("nothing changed after the cursor: %+v", again)
	}
}

func TestLevelThresholds(t *testing.T) {
	cases := []struct{ confirmations, cleared, want int }{
		{0, 0, 1}, {1, 0, 1}, {2, 0, 2}, {3, 0, 2}, {4, 0, 2}, {5, 0, 3}, {12, 0, 3},
		{2, 1, 1}, {3, 1, 2}, {5, 1, 2}, {6, 1, 3}, {3, 2, 1}, {7, 2, 3}, {1, 3, 1},
	}
	for _, c := range cases {
		if got := Level(c.confirmations, c.cleared); got != c.want {
			t.Errorf("Level(%d, %d) = %d, want %d", c.confirmations, c.cleared, got, c.want)
		}
	}
}

func TestLevelRisesWithEveryConfirmation(t *testing.T) {
	s, _ := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	steps := []struct {
		device string
		level  int
	}{{"dev-b", 2}, {"dev-c", 2}, {"dev-d", 2}, {"dev-e", 3}}
	for i, step := range steps {
		c := mustReport(t, s, step.device, -7.60004, 110.40004, "flood")
		if c.ID != first.ID || c.Confirmations != i+2 || c.Level != step.level || c.State != "active" {
			t.Fatalf("confirmation by %s: %+v", step.device, c)
		}
	}

	if c := mustVote(t, s, first.ID, "dev-f", false); c.Level != 2 || c.Confirmations != 5 || c.Clears != 1 || c.State != "active" {
		t.Fatalf("one clear vote lowers level 3 to 2: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-a", false); c.Level != 2 || c.Confirmations != 4 || c.Clears != 2 || c.State != "active" {
		t.Fatalf("a flipped vote moves one count to the other side: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-a", true); c.Level != 2 || c.Confirmations != 5 || c.Clears != 1 {
		t.Fatalf("flipping back restores the counts: %+v", c)
	}
}

func TestClearVotesLowerTheLevelBeforeRemovingTheClosure(t *testing.T) {
	s, _ := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	mustReport(t, s, "dev-b", -7.6, 110.4, "flood")
	if c := mustReport(t, s, "dev-c", -7.6, 110.4, "flood"); c.Level != 2 || c.Confirmations != 3 {
		t.Fatalf("three confirmations: %+v", c)
	}

	if c := mustVote(t, s, first.ID, "dev-d", false); c.Level != 2 || c.State != "active" {
		t.Fatalf("net 2 stays level 2: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-e", false); c.Level != 1 || c.State != "pending" || c.Clears != 2 {
		t.Fatalf("two clear votes below three confirmations only lower the level: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-f", false); c.State != "open" {
		t.Fatalf("clear votes matching the confirmations remove it: %+v", c)
	}
}

func TestClosureIsRemovedByTwoClearVotes(t *testing.T) {
	s, _ := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "landslide")
	full := mustDelta(t, s, 0)
	other := mustReport(t, s, "dev-c", -7.6, 110.4, "flood")
	if other.ID == first.ID {
		t.Fatal("a different kind must not merge")
	}

	if c := mustVote(t, s, first.ID, "dev-b", false); c.State != "pending" || c.Clears != 1 || c.Level != 1 {
		t.Fatalf("one clear vote removed it: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-c", false); c.State != "open" {
		t.Fatalf("two clear votes must remove it: %+v", c)
	}
	d := mustDelta(t, s, full.Cursor)
	if d == nil || d.Reset || len(d.Removed) != 1 || d.Removed[0] != first.ID || len(d.Items) != 1 || d.Items[0].ID != other.ID {
		t.Fatalf("removal delta: %+v", d)
	}
	if _, err := s.Vote(context.Background(), slug, first.ID, "dev-d", true); !errors.Is(err, ErrNotFound) {
		t.Fatalf("vote on removed closure: %v", err)
	}
	if reopened := mustReport(t, s, "dev-d", -7.6, 110.4, "landslide"); reopened.ID == first.ID || reopened.State != "pending" || reopened.Confirmations != 1 {
		t.Fatalf("a report after the removal starts a new closure: %+v", reopened)
	}
}

func TestRepeatedVoteChangesNothing(t *testing.T) {
	s, now := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	mustReport(t, s, "dev-b", -7.6, 110.4, "flood")
	d := mustDelta(t, s, 0)
	updated := d.Items[0].UpdatedAt

	*now = now.Add(5 * time.Minute)
	if c := mustReport(t, s, "dev-a", -7.6, 110.4, "flood"); c.ID != first.ID || c.Confirmations != 2 || c.UpdatedAt != updated {
		t.Fatalf("the same device reporting again changes nothing: %+v", c)
	}
	if c := mustVote(t, s, first.ID, "dev-b", true); c.Confirmations != 2 || c.Clears != 0 || c.UpdatedAt != updated {
		t.Fatalf("repeating a vote changes nothing: %+v", c)
	}
	if got := mustDelta(t, s, d.Cursor); got != nil {
		t.Fatalf("a repeated vote must not advance the cursor: %+v", got)
	}
	if full := mustDelta(t, s, 0); full == nil || full.Cursor != d.Cursor {
		t.Fatalf("cursor moved on a repeated vote: %+v", full)
	}

	mustVote(t, s, first.ID, "dev-c", false)
	repeat := mustVote(t, s, first.ID, "dev-c", false)
	if repeat.Clears != 1 || repeat.Confirmations != 2 {
		t.Fatalf("a repeated clear vote is counted once: %+v", repeat)
	}
}

func TestFlippingAVoteChangesCountsAndAdvancesTheCursor(t *testing.T) {
	s, now := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	mustReport(t, s, "dev-b", -7.6, 110.4, "flood")
	d := mustDelta(t, s, 0)
	if d.Items[0].Level != 2 || d.Items[0].Confirmations != 2 {
		t.Fatalf("two devices: %+v", d.Items[0])
	}

	*now = now.Add(time.Minute)
	flipped := mustVote(t, s, first.ID, "dev-b", false)
	if flipped.Confirmations != 1 || flipped.Clears != 1 || flipped.Level != 1 || flipped.State != "pending" || flipped.UpdatedAt != now.Unix() {
		t.Fatalf("flipped vote: %+v", flipped)
	}
	up := mustDelta(t, s, d.Cursor)
	if up == nil || up.Reset || up.Cursor <= d.Cursor || len(up.Items) != 1 || len(up.Removed) != 0 {
		t.Fatalf("flip delta: %+v", up)
	}
	if got := up.Items[0]; got.ID != first.ID || got.Confirmations != 1 || got.Clears != 1 || got.Level != 1 {
		t.Fatalf("clients must receive the new counts: %+v", got)
	}

	mustVote(t, s, first.ID, "dev-b", true)
	back := mustDelta(t, s, up.Cursor)
	if back == nil || back.Cursor <= up.Cursor || len(back.Items) != 1 || back.Items[0].Level != 2 || back.Items[0].Clears != 0 {
		t.Fatalf("flipping back is a change too: %+v", back)
	}
}

func TestExpiryIsFixedAtTwentyFourHours(t *testing.T) {
	s, now := newStore(t)
	start := now.Unix()
	first := mustReport(t, s, "dev-a", -7.7, 110.3, "blocked")
	if first.ExpiresAt != start+daySeconds || first.CreatedAt != start {
		t.Fatalf("expiry %d, created %d", first.ExpiresAt, first.CreatedAt)
	}
	seen := mustDelta(t, s, 0)

	*now = now.Add(20 * time.Hour)
	late := mustReport(t, s, "dev-b", -7.7, 110.3, "blocked")
	if late.ID != first.ID || late.Level != 2 || late.ExpiresAt != start+daySeconds || late.CreatedAt != start {
		t.Fatalf("a confirmation at hour 20 must not extend the closure: %+v", late)
	}
	mustVote(t, s, first.ID, "dev-c", true)
	seen = mustDelta(t, s, seen.Cursor)

	*now = now.Add(3*time.Hour + 59*time.Minute)
	if got := mustDelta(t, s, seen.Cursor); got != nil {
		t.Fatalf("still alive at 23h59m: %+v", got)
	}
	if full := mustDelta(t, s, 0); len(full.Items) != 1 || full.Items[0].ExpiresAt != start+daySeconds {
		t.Fatalf("still listed at 23h59m: %+v", full)
	}

	*now = now.Add(2 * time.Minute)
	gone := mustDelta(t, s, seen.Cursor)
	if gone == nil || len(gone.Removed) != 1 || gone.Removed[0] != first.ID || len(gone.Items) != 0 {
		t.Fatalf("expired 24h after the report: %+v", gone)
	}
	if _, err := s.Vote(context.Background(), slug, first.ID, "dev-d", true); !errors.Is(err, ErrNotFound) {
		t.Fatalf("vote on an expired closure: %v", err)
	}
}

func TestReportAfterExpiryStartsANewClosure(t *testing.T) {
	s, now := newStore(t)
	first := mustReport(t, s, "dev-a", -7.7, 110.3, "flood")
	*now = now.Add(time.Duration(daySeconds)*time.Second + time.Minute)

	second := mustReport(t, s, "dev-b", -7.7, 110.3, "flood")
	if second.ID == first.ID || second.State != "pending" || second.Confirmations != 1 || second.Level != 1 ||
		second.CreatedAt != now.Unix() || second.ExpiresAt != now.Unix()+daySeconds {
		t.Fatalf("an expired closure must not absorb a new report: %+v", second)
	}
	if d := mustDelta(t, s, 0); len(d.Items) != 1 || d.Items[0].ID != second.ID {
		t.Fatalf("only the new closure is listed: %+v", d)
	}
}

func TestNearbyReportsMergeAndFarOnesDoNot(t *testing.T) {
	s, _ := newStore(t)
	first := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	if near := mustReport(t, s, "dev-b", -7.6004, 110.4, "flood"); near.ID != first.ID {
		t.Fatalf("44 m away must merge: %+v", near)
	}
	if far := mustReport(t, s, "dev-c", -7.6006, 110.4, "flood"); far.ID == first.ID {
		t.Fatalf("67 m away must not merge: %+v", far)
	}
	if other := mustReport(t, s, "dev-c", -7.6, 110.4, "debris"); other.ID == first.ID {
		t.Fatalf("another kind must not merge: %+v", other)
	}
}

func TestReportsAreAcceptedAnywhereInIndonesia(t *testing.T) {
	s, _ := newStore(t)
	places := []struct {
		name     string
		lat, lng float64
	}{
		{"Jakarta", -6.2, 106.8}, {"Jayapura", -2.5, 140.7}, {"Banda Aceh", 5.55, 95.32}, {"Kupang", -10.17, 123.6},
	}
	for _, p := range places {
		if c := mustReport(t, s, "dev-a", p.lat, p.lng, "blocked"); c.State != "pending" || c.Lat != p.lat || c.Lng != p.lng {
			t.Fatalf("%s: %+v", p.name, c)
		}
	}
	if d := mustDelta(t, s, 0); d == nil || len(d.Items) != len(places) {
		t.Fatalf("every place is listed: %+v", d)
	}

	outside := []struct{ lat, lng float64 }{
		{35.0, 139.0}, {0, 0}, {-12, 110}, {-6.2, 141.6}, {7, 100}, {math.NaN(), 110}, {-6, math.Inf(1)},
	}
	for _, p := range outside {
		if _, err := s.Report(context.Background(), slug, "dev-a", p.lat, p.lng, "blocked"); !errors.Is(err, ErrInvalid) {
			t.Errorf("Report(%v, %v) = %v, want %v", p.lat, p.lng, err, ErrInvalid)
		}
	}
}

func TestClosuresAreSharedAcrossRegions(t *testing.T) {
	s, _ := newStore(t, "other-region")
	ctx := context.Background()

	c, err := s.Report(ctx, "other-region", "dev-a", -6.2, 106.8, "blocked")
	if err != nil || c.State != "pending" {
		t.Fatalf("report through another region: %+v %v", c, err)
	}
	d, err := s.Changes(ctx, slug, 0)
	if err != nil || d == nil || len(d.Items) != 1 || d.Items[0].ID != c.ID {
		t.Fatalf("every region sees the same list: %+v %v", d, err)
	}
	v, err := s.Vote(ctx, slug, c.ID, "dev-b", true)
	if err != nil || v.Level != 2 || v.Confirmations != 2 {
		t.Fatalf("a vote through another region counts: %+v %v", v, err)
	}
	m, err := s.Report(ctx, slug, "dev-c", -6.2, 106.8, "blocked")
	if err != nil || m.ID != c.ID || m.Confirmations != 3 {
		t.Fatalf("reports from different regions merge: %+v %v", m, err)
	}
}

func TestClosureExpiryAndPurge(t *testing.T) {
	s, now := newStore(t)
	c := mustReport(t, s, "dev-a", -7.7, 110.3, "blocked")
	mustReport(t, s, "dev-b", -7.7, 110.3, "blocked")
	start := mustDelta(t, s, 0)

	*now = now.Add(TTL + time.Minute)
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

func TestClosureReportedAfterAPurgeReachesCaughtUpClients(t *testing.T) {
	s, now := newStore(t)
	mustReport(t, s, "dev-a", -7.7, 110.3, "blocked")
	start := mustDelta(t, s, 0)

	*now = now.Add(TTL + time.Minute)
	expired := mustDelta(t, s, start.Cursor)
	if expired == nil || len(expired.Removed) != 1 {
		t.Fatalf("expiry delta: %+v", expired)
	}

	*now = now.Add(Retain + time.Hour)
	if got := mustDelta(t, s, expired.Cursor); got != nil {
		t.Fatalf("a client that saw the removal needs nothing: %+v", got)
	}
	var left int
	s.db.QueryRow(`SELECT COUNT(*) FROM road_closures`).Scan(&left)
	if left != 0 {
		t.Fatalf("the table must be empty after the purge, %d rows left", left)
	}

	fresh := mustReport(t, s, "dev-b", -7.8, 110.2, "flood")
	got := mustDelta(t, s, expired.Cursor)
	if got == nil || got.Reset || len(got.Items) != 1 || got.Items[0].ID != fresh.ID || got.Cursor <= expired.Cursor {
		t.Fatalf("a new closure after a purge must outrank every cursor handed out before: %+v", got)
	}
}

func TestEveryExpiredClosureGetsItsOwnSequence(t *testing.T) {
	s, now := newStore(t)
	n := PageSize + 5
	insertMany(t, s, n, "active", now.Unix()-2*daySeconds, now.Unix()-1)

	removed := map[string]bool{}
	cursor := int64(n)
	for range 5 {
		d := mustDelta(t, s, cursor)
		if d == nil {
			break
		}
		if d.Reset {
			t.Fatalf("an up-to-date cursor must not reset: %+v", d)
		}
		for _, id := range d.Removed {
			removed[id] = true
		}
		cursor = d.Cursor
		if !d.More {
			break
		}
	}
	if len(removed) != n {
		t.Fatalf("a page boundary lost expired closures: got %d of %d", len(removed), n)
	}
}

func TestFullListKeepsTheNewestClosures(t *testing.T) {
	s, now := newStore(t)
	n := MaxActive + 5
	insertMany(t, s, n, "active", now.Unix(), now.Unix()+daySeconds)

	d := mustDelta(t, s, 0)
	if d == nil || !d.Reset || len(d.Items) != MaxActive || d.Cursor != int64(n) {
		t.Fatalf("full list: %+v", d)
	}
	if first, last := d.Items[0].ID, d.Items[len(d.Items)-1].ID; first != "bulk-0006" || last != fmt.Sprintf("bulk-%04d", n) {
		t.Fatalf("the oldest closures are dropped, order is oldest first: %s .. %s", first, last)
	}
	for i := 1; i < len(d.Items); i++ {
		if d.Items[i-1].ID >= d.Items[i].ID {
			t.Fatalf("items must stay in change order: %s then %s", d.Items[i-1].ID, d.Items[i].ID)
		}
	}
}

func TestActiveInReturnsLiveClosuresInsideTheBox(t *testing.T) {
	s, now := newStore(t)
	ctx := context.Background()
	box := s.regions.Get(slug).Region.BBox

	near := mustReport(t, s, "dev-a", -7.6, 110.4, "flood")
	mustReport(t, s, "dev-a", -6.2, 106.8, "flood")
	mustReport(t, s, "dev-b", -6.2, 106.8, "flood")
	mustReport(t, s, "dev-b", -7.6, 110.4, "flood")

	got, err := s.ActiveIn(ctx, box)
	if err != nil || len(got) != 1 || got[0].ID != near.ID || got[0].Level != 2 || got[0].Confirmations != 2 {
		t.Fatalf("only the closure inside the box: %+v %v", got, err)
	}
	if all, err := s.ActiveIn(ctx, geo.Indonesia); err != nil || len(all) != 2 {
		t.Fatalf("the national box holds both: %+v %v", all, err)
	}

	mustVote(t, s, near.ID, "dev-c", false)
	if got, err := s.ActiveIn(ctx, box); err != nil || len(got) != 0 {
		t.Fatalf("a disputed closure no longer steers routes: %+v %v", got, err)
	}
	if d := mustDelta(t, s, 0); len(d.Items) != 2 {
		t.Fatalf("a disputed closure stays on the map: %+v", d)
	}
	mustVote(t, s, near.ID, "dev-d", false)
	if got, err := s.ActiveIn(ctx, box); err != nil || len(got) != 0 {
		t.Fatalf("a removed closure is not returned: %+v %v", got, err)
	}

	*now = now.Add(TTL + time.Minute)
	if all, err := s.ActiveIn(ctx, geo.Indonesia); err != nil || len(all) != 0 {
		t.Fatalf("an expired closure is not returned even before a sweep: %+v %v", all, err)
	}
}

func TestClosureValidation(t *testing.T) {
	s, _ := newStore(t)
	ctx := context.Background()
	live := mustReport(t, s, "dev-a", -7.6, 110.4, "blocked")
	cases := []struct {
		slug, kind string
		lat, lng   float64
		want       error
	}{
		{slug, "meteor", -7.6, 110.4, ErrInvalid},
		{slug, "blocked", 35.0, 139.0, ErrInvalid},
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
	if _, err := s.Vote(ctx, "nowhere", live.ID, "dev-b", true); !errors.Is(err, ErrNotFound) {
		t.Errorf("vote through an unknown region: %v", err)
	}
	if _, err := s.Changes(ctx, "nowhere", 0); !errors.Is(err, ErrNotFound) {
		t.Errorf("changes for unknown region: %v", err)
	}
}
