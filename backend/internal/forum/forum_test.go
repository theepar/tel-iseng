package forum

import (
	"context"
	"errors"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

const testRegion = "magelang-sleman"

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *clock) advance(d time.Duration) {
	c.mu.Lock()
	c.t = c.t.Add(d)
	c.mu.Unlock()
}

type env struct {
	s      *Store
	clock  *clock
	poskos []Posko
}

func newEnv(t *testing.T, poskos ...Posko) *env {
	t.Helper()
	regions, err := region.Load("../testdata")
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "f.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	e := &env{clock: &clock{t: time.Unix(1_800_000_000, 0)}, poskos: poskos}
	e.s = NewStore(db, regions, func(context.Context, string) ([]Posko, error) { return e.poskos, nil })
	e.s.Now = e.clock.now
	return e
}

func (e *env) refresh() { e.clock.advance(SyncEvery + time.Second) }

func posko(id, name string) Posko {
	return Posko{ID: id, Name: name, Address: "Balai " + name, Needs: "Air bersih", Lat: -7.6, Lng: 110.4}
}

func (e *env) list(t *testing.T, cursor int64) *Delta {
	t.Helper()
	d, err := e.s.Changes(context.Background(), testRegion, cursor)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func TestEveryPoskoGetsAForum(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"), posko("b", "Posko B"))
	d := e.list(t, 0)
	if d == nil || !d.Reset || len(d.Items) != 2 {
		t.Fatalf("first list: %+v", d)
	}
	f := d.Items[0]
	if f.ID != ForumID(testRegion, f.PoskoID) || f.Region != testRegion || f.Status != "open" ||
		f.Name == "" || f.Needs != "Air bersih" || f.Lat != -7.6 || f.Lng != 110.4 {
		t.Fatalf("forum must carry the posko name, place and needs: %+v", f)
	}
	if again := e.list(t, d.Cursor); again != nil {
		t.Fatalf("nothing changed: %+v", again)
	}
}

func TestForumFollowsItsPosko(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"), posko("b", "Posko B"))
	cursor := e.list(t, 0).Cursor

	e.poskos[1].Needs = "Selimut"
	e.refresh()
	d := e.list(t, cursor)
	if d == nil || len(d.Items) != 1 || d.Items[0].PoskoID != "b" || d.Items[0].Needs != "Selimut" {
		t.Fatalf("a changed need must reach clients: %+v", d)
	}
	cursor = d.Cursor

	e.poskos = e.poskos[1:]
	e.refresh()
	d = e.list(t, cursor)
	if d == nil || len(d.Items) != 0 || len(d.Removed) != 1 || d.Removed[0] != ForumID(testRegion, "a") {
		t.Fatalf("a posko that is gone closes its forum: %+v", d)
	}
	cursor = d.Cursor

	e.poskos = append(e.poskos, posko("a", "Posko A"))
	e.refresh()
	d = e.list(t, cursor)
	if d == nil || len(d.Items) != 1 || d.Items[0].PoskoID != "a" || d.Items[0].Status != "open" {
		t.Fatalf("a posko that returns reopens its forum: %+v", d)
	}
}

func TestSyncIsThrottled(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	cursor := e.list(t, 0).Cursor
	e.poskos = append(e.poskos, posko("b", "Posko B"))
	if d := e.list(t, cursor); d != nil {
		t.Fatalf("the posko list is read at most every %v: %+v", SyncEvery, d)
	}
	e.refresh()
	if d := e.list(t, cursor); d == nil || len(d.Items) != 1 {
		t.Fatalf("after the interval the new posko appears: %+v", d)
	}
}

func TestMessagesArePlainText(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	id := ForumID(testRegion, "a")
	ctx := context.Background()

	m, err := e.s.Post(ctx, "devicealpha", id, NewMessage{ClientID: "client-001", DisplayName: "Budi", Text: "  butuh   selimut  "})
	if err != nil {
		t.Fatal(err)
	}
	if m.Text != "butuh selimut" || m.Name != "Budi" || m.Tag != "DEVI" {
		t.Fatalf("posted message: %+v", m)
	}
	var name, text string
	if err := e.s.db.QueryRow(`SELECT name, text FROM forum_messages WHERE id = ?`, m.ID).Scan(&name, &text); err != nil {
		t.Fatal(err)
	}
	if name != "Budi" || text != "butuh selimut" {
		t.Fatalf("stored row is not readable plain text: %q %q", name, text)
	}

	retry, err := e.s.Post(ctx, "devicealpha", id, NewMessage{ClientID: "client-001", Text: "lain"})
	if err != nil || retry.ID != m.ID || retry.Text != "butuh selimut" {
		t.Fatalf("a retry with the same client id returns the first message: %+v %v", retry, err)
	}
	if _, err := e.s.Post(ctx, "devicealpha", id, NewMessage{ClientID: "client-002", Text: "BUTUH selimut"}); !errors.Is(err, ErrDuplicateText) {
		t.Fatalf("same text again right away: %v", err)
	}

	page, err := e.s.Messages(ctx, id, 0, 10)
	if err != nil || len(page.Items) != 1 || page.Items[0].Text != "butuh selimut" || page.More {
		t.Fatalf("read back: %+v %v", page, err)
	}
	if page, _ := e.s.Messages(ctx, id, m.ID, 10); len(page.Items) != 0 {
		t.Fatalf("after the last id: %+v", page)
	}
}

func TestNameFollowsTheDevice(t *testing.T) {
	e := newEnv(t, posko("p1", "Posko Satu"), posko("p2", "Posko Dua"))
	e.refresh()
	items := e.list(t, 0).Items
	a, b := items[0].ID, items[1].ID
	ctx := context.Background()
	post := func(device, forumID, clientID, name, text string, replyTo int64) *Message {
		t.Helper()
		m, err := e.s.Post(ctx, device, forumID, NewMessage{ClientID: clientID, DisplayName: name, Text: text, ReplyTo: replyTo})
		if err != nil {
			t.Fatal(err)
		}
		return m
	}
	names := func(forumID string) []string {
		t.Helper()
		page, err := e.s.Messages(ctx, forumID, 0, MaxPage)
		if err != nil {
			t.Fatal(err)
		}
		var out []string
		for _, m := range page.Items {
			name := m.Name
			if m.ReplyTo != nil {
				name += " > " + m.ReplyTo.Name
			}
			out = append(out, name)
		}
		return out
	}

	first := post("devicealpha", a, "client-001", "Raisa", "satu", 0)
	post("devicebravo", a, "client-002", "Dep", "dua", first.ID)
	sub, err := e.s.Subscribe(a)
	if err != nil {
		t.Fatal(err)
	}
	defer sub.Cancel()

	post("devicealpha", b, "client-003", "Raisa-123", "tiga", 0)
	if got := names(a); !slices.Equal(got, []string{"Raisa-123", "Dep > Raisa-123"}) {
		t.Fatalf("a message renames the older ones: %v", got)
	}
	if ev := <-sub.C; ev.Rename == nil || ev.Rename.Name != "Raisa-123" || !slices.Equal(ev.Rename.IDs, []int64{first.ID}) {
		t.Fatalf("readers are told: %+v", ev)
	}

	if err := e.s.Rename(ctx, "devicealpha", "  Rai  "); err != nil {
		t.Fatal(err)
	}
	if got := names(a); !slices.Equal(got, []string{"Rai", "Dep > Rai"}) {
		t.Fatalf("renaming without a message: %v", got)
	}
	if got := names(b); !slices.Equal(got, []string{"Rai"}) {
		t.Fatalf("every forum follows: %v", got)
	}
	if ev := <-sub.C; ev.Rename == nil || ev.Rename.Name != "Rai" {
		t.Fatalf("readers are told: %+v", ev)
	}

	post("devicealpha", a, "client-004", "", "empat", 0)
	if got := names(a); got[0] != "Rai" {
		t.Fatalf("a message without a name keeps the older names: %v", got)
	}
	for _, bad := range []string{"", "   ", strings.Repeat("n", MaxDisplayName+1)} {
		if err := e.s.Rename(ctx, "devicealpha", bad); !errors.Is(err, ErrBadMessage) {
			t.Fatalf("%q: %v", bad, err)
		}
	}
}

func TestPostValidation(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	id := ForumID(testRegion, "a")
	ctx := context.Background()
	bad := []NewMessage{
		{ClientID: "short", Text: "halo"},
		{ClientID: "client-001", Text: "   "},
		{ClientID: "client-001", Text: strings.Repeat("x", MaxText+1)},
		{ClientID: "client-001", Text: "a\x00b"},
		{ClientID: "client-001", Text: "halo", DisplayName: strings.Repeat("n", MaxDisplayName+1)},
	}
	for i, in := range bad {
		if _, err := e.s.Post(ctx, "device1", id, in); !errors.Is(err, ErrBadMessage) {
			t.Errorf("case %d: %v, want bad_message", i, err)
		}
	}
	if _, err := e.s.Post(ctx, "device1", ForumID(testRegion, "nope"), NewMessage{ClientID: "client-001", Text: "halo"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown posko: %v", err)
	}
	if _, err := e.s.Post(ctx, "device1", "nowhere:a", NewMessage{ClientID: "client-001", Text: "halo"}); !errors.Is(err, ErrNotFound) {
		t.Fatalf("unknown region: %v", err)
	}
	if _, err := e.s.Messages(ctx, "nowhere:a", 0, 10); !errors.Is(err, ErrNotFound) {
		t.Fatalf("read unknown region: %v", err)
	}
	if m, err := e.s.Post(ctx, "device1", id, NewMessage{ClientID: "client-009", Text: "halo"}); err != nil || m.Name == "" {
		t.Fatalf("a missing display name falls back to a default: %+v %v", m, err)
	}
}

func TestForumIsCreatedOnFirstUse(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	if _, err := e.s.Post(context.Background(), "device1", ForumID(testRegion, "a"), NewMessage{ClientID: "client-001", Text: "halo"}); err != nil {
		t.Fatalf("a client that knows the posko id can post before it ever listed forums: %v", err)
	}
}

func TestClosedForumReadsButRejectsPosts(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	id := ForumID(testRegion, "a")
	ctx := context.Background()
	e.list(t, 0)
	if _, err := e.s.Post(ctx, "device1", id, NewMessage{ClientID: "client-001", Text: "halo"}); err != nil {
		t.Fatal(err)
	}
	e.poskos = nil
	e.refresh()
	if _, err := e.s.Post(ctx, "device1", id, NewMessage{ClientID: "client-002", Text: "masih ada?"}); !errors.Is(err, ErrClosed) {
		t.Fatalf("post to a closed forum: %v", err)
	}
	if page, err := e.s.Messages(ctx, id, 0, 10); err != nil || len(page.Items) != 1 {
		t.Fatalf("history stays readable: %+v %v", page, err)
	}
	if m, err := e.s.Post(ctx, "device1", id, NewMessage{ClientID: "client-001", Text: "halo"}); err != nil || m.Text != "halo" {
		t.Fatalf("a retry of an old message still answers: %+v %v", m, err)
	}

	e.clock.advance(ClosedRetain + time.Hour)
	if _, err := e.s.Messages(ctx, id, 0, 10); !errors.Is(err, ErrNotFound) {
		t.Fatalf("a long closed forum is gone: %v", err)
	}
}

func TestRemovalNoticeExpiresIntoReset(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"), posko("b", "Posko B"))
	stale := e.list(t, 0).Cursor
	e.poskos = e.poskos[1:]
	e.refresh()
	cursor := e.list(t, stale).Cursor
	if cursor <= stale {
		t.Fatal("removal must move the cursor")
	}
	e.clock.advance(RemovalRetain + time.Hour)
	d := e.list(t, stale)
	if d == nil || !d.Reset || len(d.Items) != 1 || d.Items[0].PoskoID != "b" {
		t.Fatalf("a cursor older than the removal notice reloads the list: %+v", d)
	}
}

func TestMessageLimits(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	e.s.MaxMessagesPerForum = 3
	id := ForumID(testRegion, "a")
	ctx := context.Background()
	for i := range 5 {
		text := "pesan nomor " + string(rune('a'+i))
		if _, err := e.s.Post(ctx, "device1", id, NewMessage{ClientID: "client-00" + string(rune('1'+i)), Text: text}); err != nil {
			t.Fatal(err)
		}
		e.clock.advance(SameTextWindow)
	}
	page, _ := e.s.Messages(ctx, id, 0, 10)
	if len(page.Items) != 3 || page.Items[0].Text != "pesan nomor c" {
		t.Fatalf("only the newest 3 stay: %+v", page.Items)
	}
	d := e.list(t, 0)
	if d.Items[0].MessageCount != 3 {
		t.Fatalf("message_count: %d", d.Items[0].MessageCount)
	}

	e.clock.advance(MessageRetention + time.Hour)
	if page, _ := e.s.Messages(ctx, id, 0, 10); len(page.Items) != 0 {
		t.Fatalf("old messages expire: %+v", page.Items)
	}
}

func TestReplyQuotesTheMessageInTheSameForum(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"), posko("b", "Posko B"))
	ctx := context.Background()
	a, b := ForumID(testRegion, "a"), ForumID(testRegion, "b")
	first, err := e.s.Post(ctx, "aaaa1111", a, NewMessage{ClientID: "client-0001", DisplayName: "Sari", Text: strings.Repeat("x", 200)})
	if err != nil {
		t.Fatal(err)
	}
	reply, err := e.s.Post(ctx, "bbbb2222", a, NewMessage{ClientID: "client-0002", Text: "siap", ReplyTo: first.ID})
	if err != nil {
		t.Fatal(err)
	}
	if reply.ReplyTo == nil || reply.ReplyTo.ID != first.ID || reply.ReplyTo.Name != "Sari" || len([]rune(reply.ReplyTo.Text)) != quoteRunes+1 {
		t.Fatalf("quote: %+v", reply.ReplyTo)
	}
	again, err := e.s.Post(ctx, "bbbb2222", a, NewMessage{ClientID: "client-0002", Text: "siap", ReplyTo: first.ID})
	if err != nil || again.ReplyTo == nil {
		t.Fatalf("retry: %+v %v", again, err)
	}
	other, err := e.s.Post(ctx, "cccc3333", b, NewMessage{ClientID: "client-0003", Text: "halo", ReplyTo: first.ID})
	if err != nil || other.ReplyTo != nil {
		t.Fatalf("reply across forums: %+v %v", other, err)
	}
	page, err := e.s.Messages(ctx, a, 0, 10)
	if err != nil || len(page.Items) != 2 || page.Items[0].ReplyTo != nil || page.Items[1].ReplyTo == nil || page.Items[1].ReplyTo.ID != first.ID {
		t.Fatalf("page: %+v %v", page, err)
	}
}

func TestMembersShareLocationOnlyWithParticipants(t *testing.T) {
	e := newEnv(t, posko("a", "Posko A"))
	ctx := context.Background()
	a := ForumID(testRegion, "a")
	if _, err := e.s.Post(ctx, "aaaa1111", a, NewMessage{ClientID: "client-0001", DisplayName: "Sari", Text: "halo"}); err != nil {
		t.Fatal(err)
	}
	if err := e.s.SetPresence(ctx, "bbbb2222", a, "Budi", -7.55, 110.44); err != nil {
		t.Fatal(err)
	}
	if err := e.s.SetPresence(ctx, "bbbb2222", a, "Budi", 0, 0); !errors.Is(err, ErrBadMessage) {
		t.Fatalf("zero point: %v", err)
	}
	outsider, err := e.s.Members(ctx, "cccc3333", a)
	if err != nil || len(outsider.Items) != 2 || !outsider.LocationsHidden {
		t.Fatalf("outsider: %+v %v", outsider, err)
	}
	for _, m := range outsider.Items {
		if m.Lat != nil || m.Lng != nil {
			t.Fatalf("location leaked: %+v", m)
		}
	}
	member, err := e.s.Members(ctx, "aaaa1111", a)
	if err != nil || member.LocationsHidden || !member.Items[0].Mine {
		t.Fatalf("member: %+v %v", member, err)
	}
	if m := member.Items[1]; m.Name != "Budi" || m.Lat == nil || *m.Lat != -7.55 {
		t.Fatalf("shared location: %+v", m)
	}
	e.clock.advance(PresenceRetention + time.Second)
	later, err := e.s.Members(ctx, "aaaa1111", a)
	if err != nil || len(later.Items) != 1 {
		t.Fatalf("expired presence: %+v %v", later, err)
	}
	if err := e.s.ClearPresence(ctx, "bbbb2222", a); err != nil {
		t.Fatal(err)
	}
}
