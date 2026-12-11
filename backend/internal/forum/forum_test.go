package forum

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/seal"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

const slug = "magelang-sleman"

type env struct {
	s   *Store
	db  *sql.DB
	now *time.Time
	ctx context.Context
}

func newEnv(t *testing.T, devices ...string) *env {
	t.Helper()
	regions, err := region.Load("../../data")
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "f.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	if len(devices) == 0 {
		devices = []string{"dev-aaaa", "dev-bbbb", "dev-cccc"}
	}
	for _, id := range devices {
		if _, err := db.Exec(`INSERT INTO devices (device_id, pubkey, created_at, last_seen) VALUES (?, ?, 0, 0)`,
			id, []byte(id)); err != nil {
			t.Fatal(err)
		}
	}
	sl, err := seal.New(bytes.Repeat([]byte{7}, 32))
	if err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1_800_000_000, 0)
	s := NewStore(db, regions, sl)
	s.Now = func() time.Time { return now }
	return &env{s: s, db: db, now: &now, ctx: context.Background()}
}

func (e *env) advance(d time.Duration) { *e.now = e.now.Add(d) }

func (e *env) create(t *testing.T, device, title string) *Forum {
	t.Helper()
	f, err := e.s.Create(e.ctx, slug, device, NewForum{Title: title, Lat: -7.6, Lng: 110.4})
	if err != nil {
		t.Fatalf("create %q: %v", title, err)
	}
	return f
}

func (e *env) delta(t *testing.T, cursor int64) *Delta {
	t.Helper()
	d, err := e.s.Changes(e.ctx, slug, cursor, "")
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func (e *env) post(t *testing.T, device, forumID, clientID, text string) *Message {
	t.Helper()
	m, err := e.s.Post(e.ctx, device, forumID, NewMessage{ClientID: clientID, Text: text})
	if err != nil {
		t.Fatalf("post %q: %v", text, err)
	}
	return m
}

func TestCreateValidation(t *testing.T) {
	e := newEnv(t)
	ok := NewForum{Title: "Posko Dukuh", Lat: -7.6, Lng: 110.4}

	f, err := e.s.Create(e.ctx, slug, "dev-aaaa", NewForum{
		Title: "  Posko   Dukuh  ", Description: "Dekat balai\ndesa", Address: "Jl. Raya 1", Lat: -7.6, Lng: 110.4,
	})
	if err != nil {
		t.Fatal(err)
	}
	if f.Title != "Posko Dukuh" || f.Description != "Dekat balai\ndesa" || f.Address != "Jl. Raya 1" ||
		f.Status != "open" || f.Region != slug || f.MessageCount != 0 || !f.Mine || f.ID == "" {
		t.Fatalf("created forum: %+v", f)
	}

	bad := map[string]func(*NewForum){
		"short title":     func(n *NewForum) { n.Title = "ab" },
		"blank title":     func(n *NewForum) { n.Title = "   " },
		"long title":      func(n *NewForum) { n.Title = strings.Repeat("a", MaxTitle+1) },
		"control title":   func(n *NewForum) { n.Title = "Posko\x00 X" },
		"bidi title":      func(n *NewForum) { n.Title = "Posko \u202eX" },
		"long desc":       func(n *NewForum) { n.Description = strings.Repeat("a", MaxDescription+1) },
		"control desc":    func(n *NewForum) { n.Description = "a\x07b" },
		"long address":    func(n *NewForum) { n.Address = strings.Repeat("a", MaxAddress+1) },
		"bad request id":  func(n *NewForum) { n.RequestID = "short" },
		"outside region":  func(n *NewForum) { n.Lat, n.Lng = -6.2, 106.8 },
		"zero coordinate": func(n *NewForum) { n.Lat, n.Lng = 0, 0 },
	}
	for name, mutate := range bad {
		in := ok
		mutate(&in)
		_, err := e.s.Create(e.ctx, slug, "dev-bbbb", in)
		want := ErrInvalid
		if strings.Contains(name, "region") || strings.Contains(name, "coordinate") {
			want = ErrOutOfRegion
		}
		if !errors.Is(err, want) {
			t.Errorf("%s: err = %v, want %v", name, err, want)
		}
	}
	if _, err := e.s.Create(e.ctx, "nowhere", "dev-bbbb", ok); !errors.Is(err, ErrRegionNotFound) {
		t.Fatalf("unknown region: %v", err)
	}
	// 80 multi-byte characters are fine: limits count characters, not bytes.
	long := NewForum{Title: strings.Repeat("\u00e9", MaxTitle), Lat: -7.6, Lng: 110.4}
	if _, err := e.s.Create(e.ctx, slug, "dev-bbbb", long); err != nil {
		t.Fatalf("80 characters: %v", err)
	}
}

func TestCreateIdempotentByRequestID(t *testing.T) {
	e := newEnv(t)
	in := NewForum{Title: "Posko Dukuh", Lat: -7.6, Lng: 110.4, RequestID: "req-0000001"}

	a, err := e.s.Create(e.ctx, slug, "dev-aaaa", in)
	if err != nil {
		t.Fatal(err)
	}
	again, err := e.s.Create(e.ctx, slug, "dev-aaaa", in)
	if err != nil || again.ID != a.ID {
		t.Fatalf("retry: %+v %v", again, err)
	}
	// Even a changed title returns the first forum: the request is the same.
	in.Title = "Lain lagi"
	again, err = e.s.Create(e.ctx, slug, "dev-aaaa", in)
	if err != nil || again.ID != a.ID || again.Title != "Posko Dukuh" {
		t.Fatalf("retry with other title: %+v %v", again, err)
	}
	other, err := e.s.Create(e.ctx, slug, "dev-bbbb", in)
	if err != nil || other.ID == a.ID || !other.Mine {
		t.Fatalf("other device, same request id: %+v %v", other, err)
	}
	var n int
	e.db.QueryRow(`SELECT COUNT(*) FROM forums`).Scan(&n)
	if n != 2 {
		t.Fatalf("forums = %d, want 2", n)
	}

	// A retry returns the forum even when the device is at its limit.
	for i := 0; i < MaxOpenPerDevice-1; i++ {
		e.create(t, "dev-aaaa", fmt.Sprintf("Forum %d", i))
	}
	in.Title = "Posko Dukuh"
	if again, err = e.s.Create(e.ctx, slug, "dev-aaaa", in); err != nil || again.ID != a.ID {
		t.Fatalf("retry at the limit: %+v %v", again, err)
	}
}

func TestOpenForumLimits(t *testing.T) {
	e := newEnv(t)
	var ids []string
	for i := 0; i < MaxOpenPerDevice; i++ {
		ids = append(ids, e.create(t, "dev-aaaa", fmt.Sprintf("Forum %d", i)).ID)
	}
	_, err := e.s.Create(e.ctx, slug, "dev-aaaa", NewForum{Title: "Satu lagi", Lat: -7.6, Lng: 110.4})
	if !errors.Is(err, ErrDeviceLimit) {
		t.Fatalf("fourth open forum: %v", err)
	}
	e.create(t, "dev-bbbb", "Forum lain")

	if _, err := e.s.Close(e.ctx, ids[0], "dev-aaaa"); err != nil {
		t.Fatal(err)
	}
	e.create(t, "dev-aaaa", "Setelah menutup")
}

func TestRegionForumCap(t *testing.T) {
	var devices []string
	for i := 0; i <= MaxOpenPerRegion/MaxOpenPerDevice+1; i++ {
		devices = append(devices, fmt.Sprintf("dev-%04d", i))
	}
	e := newEnv(t, devices...)
	for i := 0; i < MaxOpenPerRegion; i++ {
		e.create(t, devices[i/MaxOpenPerDevice], fmt.Sprintf("Forum %d", i))
	}
	last := devices[len(devices)-1]
	_, err := e.s.Create(e.ctx, slug, last, NewForum{Title: "Terlalu banyak", Lat: -7.6, Lng: 110.4})
	if !errors.Is(err, ErrRegionFull) {
		t.Fatalf("201st open forum: %v", err)
	}
	var first string
	e.db.QueryRow(`SELECT id FROM forums WHERE device_id = ? LIMIT 1`, devices[0]).Scan(&first)
	if _, err := e.s.Close(e.ctx, first, devices[0]); err != nil {
		t.Fatal(err)
	}
	e.create(t, last, "Ada tempat lagi")
}

func TestClose(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")

	if _, err := e.s.Close(e.ctx, f.ID, "dev-bbbb"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("close by another device: %v", err)
	}
	if _, err := e.s.Close(e.ctx, "nope", "dev-aaaa"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("close unknown forum: %v", err)
	}
	closed, err := e.s.Close(e.ctx, f.ID, "dev-aaaa")
	if err != nil || closed.Status != "closed" {
		t.Fatalf("close: %+v %v", closed, err)
	}
	again, err := e.s.Close(e.ctx, f.ID, "dev-aaaa")
	if err != nil || again.Status != "closed" || again.UpdatedAt != closed.UpdatedAt {
		t.Fatalf("close twice must be a no-op: %+v %v", again, err)
	}
	if _, err := e.s.Close(e.ctx, f.ID, "dev-bbbb"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("close by another device after closing: %v", err)
	}
}

func TestChangesCursor(t *testing.T) {
	e := newEnv(t)
	if d := e.delta(t, 0); d != nil {
		t.Fatalf("no forums at all must answer nothing: %+v", d)
	}
	a := e.create(t, "dev-aaaa", "Satu")
	b := e.create(t, "dev-bbbb", "Dua")

	full := e.delta(t, 0)
	if full == nil || !full.Reset || len(full.Items) != 2 || len(full.Removed) != 0 || full.Cursor == 0 {
		t.Fatalf("full list: %+v", full)
	}
	if full.Items[0].ID != a.ID || full.Items[1].ID != b.ID {
		t.Fatalf("items must follow creation order: %+v", full.Items)
	}
	for _, f := range full.Items {
		if f.Mine {
			t.Fatalf("unsigned reads never set mine: %+v", f)
		}
	}
	if d := e.delta(t, full.Cursor); d != nil {
		t.Fatalf("nothing changed after the cursor: %+v", d)
	}

	c := e.create(t, "dev-cccc", "Tiga")
	delta := e.delta(t, full.Cursor)
	if delta == nil || delta.Reset || len(delta.Items) != 1 || delta.Items[0].ID != c.ID || len(delta.Removed) != 0 {
		t.Fatalf("created after cursor: %+v", delta)
	}

	if _, err := e.s.Close(e.ctx, a.ID, "dev-aaaa"); err != nil {
		t.Fatal(err)
	}
	removed := e.delta(t, delta.Cursor)
	if removed == nil || len(removed.Items) != 0 || len(removed.Removed) != 1 || removed.Removed[0] != a.ID {
		t.Fatalf("closed forum must be reported as removed: %+v", removed)
	}
	if again := e.delta(t, removed.Cursor); again != nil {
		t.Fatalf("after the removal: %+v", again)
	}
	// A new client gets only open forums.
	if fresh := e.delta(t, 0); len(fresh.Items) != 2 || len(fresh.Removed) != 0 {
		t.Fatalf("fresh list: %+v", fresh)
	}
	// A cursor from the future is not trusted.
	if bogus := e.delta(t, removed.Cursor+100); bogus == nil || !bogus.Reset {
		t.Fatalf("future cursor: %+v", bogus)
	}
	if _, err := e.s.Changes(e.ctx, "nowhere", 0, ""); !errors.Is(err, ErrRegionNotFound) {
		t.Fatalf("unknown region: %v", err)
	}
}

func TestChangesMine(t *testing.T) {
	e := newEnv(t)
	a := e.create(t, "dev-aaaa", "Satu")
	e.create(t, "dev-bbbb", "Dua")
	d, err := e.s.Changes(e.ctx, slug, 0, "dev-aaaa")
	if err != nil || len(d.Items) != 2 {
		t.Fatalf("%+v %v", d, err)
	}
	if !d.Items[0].Mine || d.Items[0].ID != a.ID || d.Items[1].Mine {
		t.Fatalf("mine flags: %+v", d.Items)
	}
}

func TestChangesPages(t *testing.T) {
	var devices []string
	for i := 0; i < 70; i++ {
		devices = append(devices, fmt.Sprintf("dev-%04d", i))
	}
	e := newEnv(t, devices...)
	e.create(t, devices[0], "Awal")
	cursor := e.delta(t, 0).Cursor

	// 150 forums open and close, then 150 more open: 300 changed forums.
	var ids []string
	var owners []string
	for i := 0; i < 150; i++ {
		owner := devices[1+i/MaxOpenPerDevice]
		ids = append(ids, e.create(t, owner, fmt.Sprintf("Lama %d", i)).ID)
		owners = append(owners, owner)
	}
	for i, id := range ids {
		if _, err := e.s.Close(e.ctx, id, owners[i]); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < 150; i++ {
		e.create(t, devices[1+i/MaxOpenPerDevice], fmt.Sprintf("Baru %d", i))
	}

	first := e.delta(t, cursor)
	if first == nil || len(first.Items)+len(first.Removed) != PageSize || !first.More {
		t.Fatalf("first page: %+v", first)
	}
	second := e.delta(t, first.Cursor)
	if second == nil || len(second.Items)+len(second.Removed) != 100 || second.More {
		t.Fatalf("second page: items=%d removed=%d more=%v", len(second.Items), len(second.Removed), second.More)
	}
	if last := e.delta(t, second.Cursor); last != nil {
		t.Fatalf("after the last page: %+v", last)
	}
}

func TestIdleForumClosesAndRemovalReachesClients(t *testing.T) {
	e := newEnv(t)
	idle := e.create(t, "dev-aaaa", "Sepi")
	busy := e.create(t, "dev-bbbb", "Ramai")
	cursor := e.delta(t, 0).Cursor

	e.advance(IdleClose - time.Hour)
	e.post(t, "dev-cccc", busy.ID, "msg-000001", "masih ada orang")
	e.advance(2 * time.Hour)

	d := e.delta(t, cursor)
	if d == nil || len(d.Removed) != 1 || d.Removed[0] != idle.ID || len(d.Items) != 0 {
		t.Fatalf("idle forum must close and be removed: %+v", d)
	}
	if _, err := e.s.Post(e.ctx, "dev-cccc", idle.ID, NewMessage{ClientID: "msg-000002", Text: "halo"}); !errors.Is(err, ErrClosed) {
		t.Fatalf("post to auto-closed forum: %v", err)
	}
	// The creator's close of an auto-closed forum is the usual no-op.
	if f, err := e.s.Close(e.ctx, idle.ID, "dev-aaaa"); err != nil || f.Status != "closed" {
		t.Fatalf("close after auto close: %+v %v", f, err)
	}
	// The busy forum stays open: its message was recent activity.
	if full := e.delta(t, 0); len(full.Items) != 1 || full.Items[0].ID != busy.ID {
		t.Fatalf("open forums: %+v", full)
	}
	// The window is counted from the last message.
	e.advance(IdleClose - 3*time.Hour)
	if full := e.delta(t, 0); len(full.Items) != 1 {
		t.Fatalf("still within 7 days of the last message: %+v", full)
	}
	e.advance(2 * time.Hour)
	if full := e.delta(t, 0); len(full.Items) != 0 {
		t.Fatalf("7 days without a message: %+v", full)
	}
}

func TestPostToIdleForumBeforeSweep(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Sepi")
	e.advance(IdleClose + time.Second)
	// No sweep has run yet for this instant: the post itself must refuse.
	e.s.lastSweep.Store(e.now.Unix())
	if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "halo"}); !errors.Is(err, ErrClosed) {
		t.Fatalf("post to idle forum: %v", err)
	}
}

func TestResetAfterRemovalRetention(t *testing.T) {
	e := newEnv(t)
	a := e.create(t, "dev-aaaa", "Satu")
	e.create(t, "dev-bbbb", "Dua")
	old := e.delta(t, 0).Cursor
	if _, err := e.s.Close(e.ctx, a.ID, "dev-aaaa"); err != nil {
		t.Fatal(err)
	}

	// Within 3 days the removal is still delivered.
	e.advance(RemovalRetain - time.Hour)
	if d := e.delta(t, old); d == nil || d.Reset || len(d.Removed) != 1 {
		t.Fatalf("removal within retention: %+v", d)
	}

	// After 3 days a client with an old cursor must reload everything.
	e.advance(2 * time.Hour)
	d := e.delta(t, old)
	if d == nil || !d.Reset || len(d.Items) != 1 || len(d.Removed) != 0 {
		t.Fatalf("cursor older than the removal retention: %+v", d)
	}
	// The new cursor is usable and a forum created later is not missed.
	if again := e.delta(t, d.Cursor); again != nil {
		t.Fatalf("after reset: %+v", again)
	}
	c := e.create(t, "dev-cccc", "Tiga")
	next := e.delta(t, d.Cursor)
	if next == nil || next.Reset || len(next.Items) != 1 || next.Items[0].ID != c.ID {
		t.Fatalf("forum created after the cleanup: %+v", next)
	}

	// The archive stays readable until 30 days after closing.
	if _, err := e.s.Messages(e.ctx, a.ID, 0, 10); err != nil {
		t.Fatalf("closed forum archive: %v", err)
	}
}

func TestSeqStaysAbovePurgedAfterEveryForumIsGone(t *testing.T) {
	e := newEnv(t)
	a := e.create(t, "dev-aaaa", "Satu")
	if _, err := e.s.Close(e.ctx, a.ID, "dev-aaaa"); err != nil {
		t.Fatal(err)
	}
	e.advance(ClosedRetain + time.Hour)
	d := e.delta(t, 0)
	if d == nil || !d.Reset || len(d.Items) != 0 {
		t.Fatalf("everything purged: %+v", d)
	}
	f := e.create(t, "dev-bbbb", "Baru")
	next := e.delta(t, d.Cursor)
	if next == nil || len(next.Items) != 1 || next.Items[0].ID != f.ID {
		t.Fatalf("a client at the purge watermark must see the new forum: %+v", next)
	}
}

func TestClosedForumDeletedAfterRetention(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Satu")
	e.post(t, "dev-bbbb", f.ID, "msg-000001", "halo")
	if _, err := e.s.Close(e.ctx, f.ID, "dev-aaaa"); err != nil {
		t.Fatal(err)
	}
	e.advance(ClosedRetain - time.Hour)
	page, err := e.s.Messages(e.ctx, f.ID, 0, 10)
	if err != nil || len(page.Items) != 1 {
		t.Fatalf("archive before retention ends: %+v %v", page, err)
	}
	e.advance(2 * time.Hour)
	// Reads hide it even before any sweep ran.
	if _, err := e.s.Messages(e.ctx, f.ID, 0, 10); !errors.Is(err, ErrNotFound) {
		t.Fatalf("archive after retention: %v", err)
	}
	e.delta(t, 0)
	var forums, messages int
	e.db.QueryRow(`SELECT COUNT(*) FROM forums`).Scan(&forums)
	e.db.QueryRow(`SELECT COUNT(*) FROM forum_messages`).Scan(&messages)
	if forums != 0 || messages != 0 {
		t.Fatalf("rows left: forums=%d messages=%d", forums, messages)
	}
	if _, err := e.s.Close(e.ctx, f.ID, "dev-aaaa"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("close deleted forum: %v", err)
	}
}

func TestPostAndList(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")

	m, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "  Ada air bersih?  "})
	if err != nil {
		t.Fatal(err)
	}
	if m.Text != "Ada air bersih?" || m.Name != "Warga-DEV-" || m.Tag != "DEV-" || m.ID == 0 || m.CreatedAt != e.now.Unix() {
		t.Fatalf("message: %+v", m)
	}
	named, err := e.s.Post(e.ctx, "dev-cccc", f.ID, NewMessage{ClientID: "msg-000002", DisplayName: "  Pak   Budi ", Text: "Ada"})
	if err != nil || named.Name != "Pak Budi" {
		t.Fatalf("named message: %+v %v", named, err)
	}

	page, err := e.s.Messages(e.ctx, f.ID, 0, 10)
	if err != nil || len(page.Items) != 2 || page.More {
		t.Fatalf("list: %+v %v", page, err)
	}
	if page.Items[0] != *m || page.Items[1] != *named {
		t.Fatalf("list must match the posted messages: %+v", page.Items)
	}
	if after, _ := e.s.Messages(e.ctx, f.ID, m.ID, 10); len(after.Items) != 1 || after.Items[0].ID != named.ID {
		t.Fatalf("after: %+v", after)
	}
	if empty, err := e.s.Messages(e.ctx, f.ID, named.ID, 10); err != nil || empty.Items == nil || len(empty.Items) != 0 {
		t.Fatalf("nothing after the last: %+v %v", empty, err)
	}
	if _, err := e.s.Messages(e.ctx, "nope", 0, 10); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown forum: %v", err)
	}

	d := e.delta(t, 0)
	if d.Items[0].MessageCount != 2 {
		t.Fatalf("message_count = %d, want 2", d.Items[0].MessageCount)
	}
	if _, err := e.s.Post(e.ctx, "dev-bbbb", "nope", NewMessage{ClientID: "msg-000009", Text: "halo"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("post to unknown forum: %v", err)
	}
}

func TestMessagePaging(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Ramai")
	for i := 0; i < 7; i++ {
		e.post(t, "dev-bbbb", f.ID, fmt.Sprintf("msg-%06d", i), fmt.Sprintf("pesan %d", i))
	}
	p1, _ := e.s.Messages(e.ctx, f.ID, 0, 3)
	if len(p1.Items) != 3 || !p1.More || p1.Items[0].Text != "pesan 0" {
		t.Fatalf("page 1: %+v", p1)
	}
	p2, _ := e.s.Messages(e.ctx, f.ID, p1.Items[2].ID, 3)
	p3, _ := e.s.Messages(e.ctx, f.ID, p2.Items[2].ID, 3)
	if len(p2.Items) != 3 || !p2.More || len(p3.Items) != 1 || p3.More || p3.Items[0].Text != "pesan 6" {
		t.Fatalf("pages: %+v %+v", p2, p3)
	}
	// The limit is clamped to MaxPage and at least 1.
	if all, _ := e.s.Messages(e.ctx, f.ID, 0, 1000); len(all.Items) != 7 {
		t.Fatalf("large limit: %+v", all)
	}
	if one, _ := e.s.Messages(e.ctx, f.ID, 0, 0); len(one.Items) != 1 || !one.More {
		t.Fatalf("zero limit: %+v", one)
	}
}

func TestPostDedupesByClientID(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	first := e.post(t, "dev-bbbb", f.ID, "msg-000001", "halo semua")

	// The retry repeats the same text within the 10 s window, yet still
	// answers with the stored message instead of an error.
	retry, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "halo semua"})
	if err != nil || retry.ID != first.ID {
		t.Fatalf("retry: %+v %v", retry, err)
	}
	// Even when the text differs, the stored message wins.
	retry, err = e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "lain"})
	if err != nil || retry.ID != first.ID || retry.Text != "halo semua" {
		t.Fatalf("retry with other text: %+v %v", retry, err)
	}
	// And it works after the forum closed.
	e.s.Close(e.ctx, f.ID, "dev-aaaa")
	if retry, err = e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "halo semua"}); err != nil || retry.ID != first.ID {
		t.Fatalf("retry after close: %+v %v", retry, err)
	}
	var n int
	e.db.QueryRow(`SELECT COUNT(*) FROM forum_messages`).Scan(&n)
	var count int
	e.db.QueryRow(`SELECT message_count FROM forums`).Scan(&count)
	if n != 1 || count != 1 {
		t.Fatalf("stored %d messages, message_count %d, want 1 and 1", n, count)
	}
}

func TestSameClientIDFromAnotherDeviceIsAnotherMessage(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	a := e.post(t, "dev-bbbb", f.ID, "msg-000001", "dari b")
	b := e.post(t, "dev-cccc", f.ID, "msg-000001", "dari c")
	if a.ID == b.ID || b.Text != "dari c" {
		t.Fatalf("a=%+v b=%+v", a, b)
	}
}

func TestPostValidation(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	bad := map[string]NewMessage{
		"empty":          {ClientID: "msg-000001", Text: ""},
		"blank":          {ClientID: "msg-000001", Text: "   \t "},
		"too long":       {ClientID: "msg-000001", Text: strings.Repeat("a", MaxText+1)},
		"newline":        {ClientID: "msg-000001", Text: "satu\ndua"},
		"nul":            {ClientID: "msg-000001", Text: "a\x00b"},
		"escape":         {ClientID: "msg-000001", Text: "a\x1b[31mb"},
		"bidi override":  {ClientID: "msg-000001", Text: "a\u202eb"},
		"zero width":     {ClientID: "msg-000001", Text: "a\u200bb"},
		"long name":      {ClientID: "msg-000001", Text: "halo", DisplayName: strings.Repeat("a", MaxDisplayName+1)},
		"control name":   {ClientID: "msg-000001", Text: "halo", DisplayName: "a\x00b"},
		"no client id":   {Text: "halo"},
		"short client":   {ClientID: "short", Text: "halo"},
		"bad client id":  {ClientID: "msg 000001", Text: "halo"},
		"long client id": {ClientID: strings.Repeat("a", 65), Text: "halo"},
	}
	for name, in := range bad {
		if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, in); !errors.Is(err, ErrBadMessage) {
			t.Errorf("%s: err = %v, want %v", name, err, ErrBadMessage)
		}
	}
	good := map[string]string{
		"500 characters": strings.Repeat("\u00e9", MaxText),
		"emoji sequence": "\U0001F468\u200d\U0001F469\u200d\U0001F467 aman",
		"24 char name":   "x",
	}
	i := 0
	for name, text := range good {
		i++
		in := NewMessage{ClientID: fmt.Sprintf("msg-ok-%04d", i), Text: text}
		if name == "24 char name" {
			in.DisplayName = strings.Repeat("n", MaxDisplayName)
		}
		if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, in); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func TestPostToClosedForum(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	e.post(t, "dev-bbbb", f.ID, "msg-000001", "sebelum ditutup")
	if _, err := e.s.Close(e.ctx, f.ID, "dev-aaaa"); err != nil {
		t.Fatal(err)
	}
	// Not even the creator can write once it is closed.
	for _, dev := range []string{"dev-aaaa", "dev-bbbb"} {
		if _, err := e.s.Post(e.ctx, dev, f.ID, NewMessage{ClientID: "msg-000002", Text: "sesudah"}); !errors.Is(err, ErrClosed) {
			t.Fatalf("%s post to closed forum: %v", dev, err)
		}
	}
	page, err := e.s.Messages(e.ctx, f.ID, 0, 10)
	if err != nil || len(page.Items) != 1 || page.Items[0].Text != "sebelum ditutup" {
		t.Fatalf("closed forum stays readable: %+v %v", page, err)
	}
}

func TestSameTextWindow(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	e.post(t, "dev-bbbb", f.ID, "msg-000001", "Tolong")

	if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000002", Text: "tolong"}); !errors.Is(err, ErrDuplicateText) {
		t.Fatalf("same text right away (case ignored): %v", err)
	}
	// Another device may say the same, and the same device may say something else.
	e.post(t, "dev-cccc", f.ID, "msg-000003", "Tolong")
	e.post(t, "dev-bbbb", f.ID, "msg-000004", "Tolong lagi")

	e.advance(SameTextWindow - time.Second)
	if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000005", Text: "Tolong"}); !errors.Is(err, ErrDuplicateText) {
		t.Fatalf("still inside the window: %v", err)
	}
	e.advance(time.Second)
	e.post(t, "dev-bbbb", f.ID, "msg-000006", "Tolong")

	// A rejected post must not store anything or count.
	var n int
	e.db.QueryRow(`SELECT COUNT(*) FROM forum_messages`).Scan(&n)
	if n != 4 {
		t.Fatalf("stored %d messages, want 4", n)
	}
}

func TestMessagesSealedAtRest(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	secret := "Rahasia-Warga-Jangan-Bocor-12345"
	e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", DisplayName: "NamaTersembunyi", Text: secret})

	var raw []byte
	if err := e.db.QueryRow(`SELECT body FROM forum_messages`).Scan(&raw); err != nil {
		t.Fatal(err)
	}
	for _, plain := range []string{secret, "NamaTersembunyi", "Rahasia"} {
		if bytes.Contains(raw, []byte(plain)) {
			t.Fatalf("stored body contains %q in plain text", plain)
		}
	}
	// No other column of the message row holds the text either.
	rows, err := e.db.Query(`SELECT forum_id, device_id, client_id, CAST(body AS TEXT) FROM forum_messages`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	for rows.Next() {
		var a, b, c, d string
		rows.Scan(&a, &b, &c, &d)
		if strings.Contains(a+b+c+d, "Rahasia") {
			t.Fatal("a row column holds the text")
		}
	}

	// A different server key cannot read it; the right one can.
	other, _ := seal.New(bytes.Repeat([]byte{9}, 32))
	wrong := NewStore(e.db, e.s.regions, other)
	wrong.Now = e.s.Now
	if page, _ := wrong.Messages(e.ctx, f.ID, 0, 10); len(page.Items) != 0 {
		t.Fatalf("a wrong key must not open messages: %+v", page.Items)
	}
	if page, _ := e.s.Messages(e.ctx, f.ID, 0, 10); len(page.Items) != 1 || page.Items[0].Text != secret || page.Items[0].Name != "NamaTersembunyi" {
		t.Fatalf("right key: %+v", page.Items)
	}
}

func TestSealedBodyIsBoundToItsMessage(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	e.post(t, "dev-bbbb", f.ID, "msg-000001", "asli")
	forged := e.post(t, "dev-cccc", f.ID, "msg-000002", "palsu")

	// Copy the body of the second message onto the first.
	if _, err := e.db.Exec(`UPDATE forum_messages SET body = (SELECT body FROM forum_messages WHERE id = ?) WHERE id != ?`,
		forged.ID, forged.ID); err != nil {
		t.Fatal(err)
	}
	page, _ := e.s.Messages(e.ctx, f.ID, 0, 10)
	if len(page.Items) != 1 || page.Items[0].ID != forged.ID {
		t.Fatalf("a swapped body must not open under another message: %+v", page.Items)
	}
}

func TestMessageRetention(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	e.post(t, "dev-bbbb", f.ID, "msg-000001", "lama")
	// A forum with no message for 7 days closes, so keep it busy.
	for i := 1; i <= 5; i++ {
		e.advance(5 * 24 * time.Hour)
		e.post(t, "dev-bbbb", f.ID, fmt.Sprintf("msg-keep-%d", i), fmt.Sprintf("tetap %d", i))
	}
	e.advance(MessageRetention - 25*24*time.Hour - time.Hour)
	if page, _ := e.s.Messages(e.ctx, f.ID, 0, 10); len(page.Items) != 6 || page.Items[0].Text != "lama" {
		t.Fatalf("29 days 23 hours: %+v", page.Items)
	}
	e.advance(2 * time.Hour)

	// Hidden from reads even before any sweep.
	page, _ := e.s.Messages(e.ctx, f.ID, 0, 10)
	if len(page.Items) != 5 || page.Items[0].Text != "tetap 1" {
		t.Fatalf("after 30 days: %+v", page.Items)
	}
	// The next write runs the sweep, which deletes the row and fixes the counter.
	e.post(t, "dev-cccc", f.ID, "msg-000003", "terbaru")
	var n, count int
	e.db.QueryRow(`SELECT COUNT(*) FROM forum_messages`).Scan(&n)
	e.db.QueryRow(`SELECT message_count FROM forums`).Scan(&count)
	if n != 6 || count != 6 {
		t.Fatalf("rows=%d message_count=%d, want 6 and 6", n, count)
	}
}

func TestTag(t *testing.T) {
	for in, want := range map[string]string{"abcdefghijklmnop": "ABCD", "ab": "AB", "": ""} {
		if got := Tag(in); got != want {
			t.Errorf("Tag(%q) = %q, want %q", in, got, want)
		}
	}
}

func regionDevices() []string {
	var devices []string
	for i := 0; i <= MaxOpenPerRegion/MaxOpenPerDevice+1; i++ {
		devices = append(devices, fmt.Sprintf("dev-%04d", i))
	}
	return devices
}

func TestFullRegionEvictsTheLeastActiveIdleForum(t *testing.T) {
	devices := regionDevices()
	e := newEnv(t, devices...)
	var ids []string
	for i := 0; i < MaxOpenPerRegion; i++ {
		e.advance(time.Second)
		ids = append(ids, e.create(t, devices[i/MaxOpenPerDevice], fmt.Sprintf("Forum %d", i)).ID)
	}
	last := devices[len(devices)-1]
	in := NewForum{Title: "Baru", Lat: -7.6, Lng: 110.4}
	if _, err := e.s.Create(e.ctx, slug, last, in); !errors.Is(err, ErrRegionFull) {
		t.Fatalf("nothing is idle yet: %v", err)
	}

	// Forum 0 gets a real reply from an older device and so stays fresh.
	e.advance(EvictIdle)
	e.post(t, devices[len(devices)-2], ids[0], "msg-000001", "masih ramai")

	f, err := e.s.Create(e.ctx, slug, last, in)
	if err != nil {
		t.Fatalf("full region with idle forums: %v", err)
	}
	var status string
	e.db.QueryRow(`SELECT status FROM forums WHERE id = ?`, ids[1]).Scan(&status)
	if status != "closed" {
		t.Fatalf("the least active forum must be closed, got %q", status)
	}
	e.db.QueryRow(`SELECT status FROM forums WHERE id = ?`, ids[0]).Scan(&status)
	if status != "open" {
		t.Fatalf("an active forum must stay open, got %q", status)
	}
	var open int
	e.db.QueryRow(`SELECT COUNT(*) FROM forums WHERE region_slug = ? AND status = 'open'`, slug).Scan(&open)
	if open != MaxOpenPerRegion {
		t.Fatalf("open forums = %d, want %d", open, MaxOpenPerRegion)
	}
	d := e.delta(t, 0)
	found := false
	for _, it := range d.Items {
		found = found || it.ID == f.ID
		if it.ID == ids[1] {
			t.Fatal("the evicted forum must leave the open list")
		}
	}
	if !found {
		t.Fatal("the new forum must be listed")
	}
}

func TestPostRefreshesIdleTimerOnlyFromAgedOtherDevices(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	activity := func() int64 {
		var at int64
		e.db.QueryRow(`SELECT last_activity_at FROM forums WHERE id = ?`, f.ID).Scan(&at)
		return at
	}
	start := activity()

	e.advance(time.Hour)
	e.post(t, "dev-aaaa", f.ID, "msg-000001", "dari pembuat")
	if activity() != start {
		t.Fatal("the creator's own message must not refresh the idle timer")
	}

	e.db.Exec(`UPDATE devices SET created_at = ? WHERE device_id = 'dev-bbbb'`, e.now.Unix())
	e.advance(MinActivityDeviceAge - time.Second)
	e.post(t, "dev-bbbb", f.ID, "msg-000002", "dari perangkat baru")
	if activity() != start {
		t.Fatal("a brand-new device must not refresh the idle timer")
	}

	e.advance(time.Second)
	e.post(t, "dev-bbbb", f.ID, "msg-000003", "sudah cukup umur")
	if activity() != e.now.Unix() {
		t.Fatal("an aged device that is not the creator must refresh the idle timer")
	}

	var count int
	e.db.QueryRow(`SELECT message_count FROM forums WHERE id = ?`, f.ID).Scan(&count)
	if count != 3 {
		t.Fatalf("every message still counts: message_count = %d", count)
	}
}

func TestSpamForumClosesWhenOnlyTheCreatorKeepsPosting(t *testing.T) {
	e := newEnv(t)
	f := e.create(t, "dev-aaaa", "Spam")
	for i := 0; i < 6; i++ {
		e.advance(24 * time.Hour)
		e.post(t, "dev-aaaa", f.ID, fmt.Sprintf("msg-%06d", i), fmt.Sprintf("spam %d", i))
	}
	e.advance(24 * time.Hour)
	if full := e.delta(t, 0); full != nil && len(full.Items) != 0 {
		t.Fatalf("a forum kept alive only by its creator must close: %+v", full)
	}
}

func TestPerForumMessageCap(t *testing.T) {
	e := newEnv(t)
	e.s.MaxMessagesPerForum = 5
	f := e.create(t, "dev-aaaa", "Ramai")
	other := e.create(t, "dev-aaaa", "Lain")
	e.post(t, "dev-bbbb", other.ID, "msg-other-1", "di forum lain")
	for i := 0; i < 8; i++ {
		e.post(t, "dev-bbbb", f.ID, fmt.Sprintf("msg-%06d", i), fmt.Sprintf("pesan %d", i))
	}
	page, err := e.s.Messages(e.ctx, f.ID, 0, 100)
	if err != nil || len(page.Items) != 5 || page.Items[0].Text != "pesan 3" || page.Items[4].Text != "pesan 7" {
		t.Fatalf("only the newest 5 must stay: %+v %v", page, err)
	}
	var count int
	e.db.QueryRow(`SELECT message_count FROM forums WHERE id = ?`, f.ID).Scan(&count)
	if count != 5 {
		t.Fatalf("message_count = %d, want 5", count)
	}
	if p, _ := e.s.Messages(e.ctx, other.ID, 0, 100); len(p.Items) != 1 {
		t.Fatalf("another forum must not lose messages: %+v", p)
	}
	// A retry of a message that is still kept answers with the stored one.
	if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000007", Text: "pesan 7"}); err != nil {
		t.Fatalf("retry of a kept message: %v", err)
	}
}

func TestGlobalMessageCap(t *testing.T) {
	e := newEnv(t)
	e.s.MaxMessagesTotal = 10
	a := e.create(t, "dev-aaaa", "Satu")
	b := e.create(t, "dev-aaaa", "Dua")
	for i := 0; i < 8; i++ {
		e.post(t, "dev-bbbb", a.ID, fmt.Sprintf("msg-a-%04d", i), fmt.Sprintf("a %d", i))
	}
	for i := 0; i < 8; i++ {
		e.post(t, "dev-bbbb", b.ID, fmt.Sprintf("msg-b-%04d", i), fmt.Sprintf("b %d", i))
	}
	e.s.lastSweep.Store(0)
	if _, err := e.s.Changes(e.ctx, slug, 0, ""); err != nil {
		t.Fatal(err)
	}
	var total int
	e.db.QueryRow(`SELECT COUNT(*) FROM forum_messages`).Scan(&total)
	if total != 10 {
		t.Fatalf("rows = %d, want 10", total)
	}
	pa, _ := e.s.Messages(e.ctx, a.ID, 0, 100)
	pb, _ := e.s.Messages(e.ctx, b.ID, 0, 100)
	if len(pa.Items) != 2 || pa.Items[0].Text != "a 6" || len(pb.Items) != 8 {
		t.Fatalf("the oldest rows must go first: a=%+v b=%+v", pa.Items, pb.Items)
	}
	counts := map[string]int{}
	rows, _ := e.db.Query(`SELECT id, message_count FROM forums`)
	for rows.Next() {
		var id string
		var n int
		rows.Scan(&id, &n)
		counts[id] = n
	}
	rows.Close()
	if counts[a.ID] != 2 || counts[b.ID] != 8 {
		t.Fatalf("message_count must follow the cap: %v", counts)
	}
}

func TestInvisibleTextIsRejected(t *testing.T) {
	e := newEnv(t)
	for name, title := range map[string]string{
		"braille blanks":   "\u2800\u2800\u2800",
		"hangul fillers":   "\u3164\u3164\u3164",
		"only punctuation": "...",
		"line separator":   "ab\u2028\u2800",
	} {
		_, err := e.s.Create(e.ctx, slug, "dev-aaaa", NewForum{Title: title, Lat: -7.6, Lng: 110.4})
		if !errors.Is(err, ErrInvalid) {
			t.Errorf("title %s: %v", name, err)
		}
	}
	for name, in := range map[string]NewForum{
		"invisible description": {Title: "Posko", Description: "\u2800\u2800", Lat: -7.6, Lng: 110.4},
		"line sep description":  {Title: "Posko", Description: "a\u2028b", Lat: -7.6, Lng: 110.4},
		"invisible address":     {Title: "Posko", Address: "\u3164", Lat: -7.6, Lng: 110.4},
	} {
		if _, err := e.s.Create(e.ctx, slug, "dev-aaaa", in); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: %v", name, err)
		}
	}

	f := e.create(t, "dev-aaaa", "Posko Dukuh")
	for name, text := range map[string]string{
		"braille blank":   "\u2800\u2800",
		"hangul filler":   "\u3164",
		"line separator":  "satu\u2028dua",
		"para separator":  "satu\u2029dua",
		"only marks":      "\u0301\u0301",
		"fillers in text": "ha\u3164lo",
	} {
		if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: text}); !errors.Is(err, ErrBadMessage) {
			t.Errorf("message %s: %v", name, err)
		}
	}
	if _, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000001", Text: "halo", DisplayName: "\u3164"}); !errors.Is(err, ErrBadMessage) {
		t.Errorf("invisible display name: %v", err)
	}
	m, err := e.s.Post(e.ctx, "dev-bbbb", f.ID, NewMessage{ClientID: "msg-000002", Text: "\U0001F64F"})
	if err != nil || m.Text != "\U0001F64F" {
		t.Fatalf("an emoji-only message is visible text: %+v %v", m, err)
	}
	m, err = e.s.Post(e.ctx, "dev-cccc", f.ID, NewMessage{ClientID: "msg-000003", Text: "ada   air\u00a0bersih"})
	if err != nil || m.Text != "ada air bersih" {
		t.Fatalf("spaces are normalised like in titles: %+v %v", m, err)
	}
}
