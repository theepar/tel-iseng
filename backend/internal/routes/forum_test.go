package routes

import (
	"context"
	"crypto/ecdsa"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/groups"
)

const forumRegion = "magelang-sleman"

type forumClock struct{ unix atomic.Int64 }

func (c *forumClock) now() time.Time          { return time.Unix(c.unix.Load(), 0) }
func (c *forumClock) advance(d time.Duration) { c.unix.Add(int64(d / time.Second)) }

type forumJSON struct {
	ID           string  `json:"id"`
	Region       string  `json:"region"`
	PoskoID      string  `json:"posko_id"`
	Name         string  `json:"name"`
	Address      string  `json:"address"`
	Description  string  `json:"description"`
	Needs        string  `json:"needs"`
	Lat          float64 `json:"lat"`
	Lng          float64 `json:"lng"`
	Status       string  `json:"status"`
	MessageCount int     `json:"message_count"`
}

type forumListJSON struct {
	Cursor  int64       `json:"cursor"`
	Reset   bool        `json:"reset"`
	Items   []forumJSON `json:"items"`
	Removed []string    `json:"removed"`
}

type forumMessageJSON struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Tag       string `json:"tag"`
	Text      string `json:"text"`
	CreatedAt int64  `json:"created_at"`
}

type forumPageJSON struct {
	Items []forumMessageJSON `json:"items"`
	More  bool               `json:"more"`
}

type errJSON struct {
	Error string `json:"error"`
}

func forumServer(t *testing.T) (*testServer, *forumClock) {
	t.Helper()
	clock := &forumClock{}
	clock.unix.Store(time.Now().Unix())
	ts := newTestServer(t, false, func(d *Deps) {
		d.Forum = forum.NewStore(d.DB, d.Regions, PoskoSource(community.NewStore(d.DB, d.Regions)))
		d.Forum.Now = clock.now
	})
	return ts, clock
}

const officialPosko = forumRegion + ":shl-posko-1"

func (ts *testServer) postForumMessage(key *ecdsa.PrivateKey, forumID, clientID, text string) (int, forumMessageJSON) {
	ts.t.Helper()
	var m forumMessageJSON
	code := ts.call("POST", "/api/forums/"+forumID+"/messages",
		map[string]any{"client_id": clientID, "text": text}, key, &m)
	return code, m
}

func (ts *testServer) errorCode(method, path string, body any, key *ecdsa.PrivateKey) (int, string) {
	ts.t.Helper()
	var e errJSON
	code := ts.call(method, path, body, key, &e)
	return code, e.Error
}

func (ts *testServer) forumList() forumListJSON {
	ts.t.Helper()
	var l forumListJSON
	if code := ts.call("GET", "/api/regions/"+forumRegion+"/forums", nil, nil, &l); code != http.StatusOK {
		ts.t.Fatalf("list forums: HTTP %d", code)
	}
	return l
}

func TestEveryPoskoHasAPublicForum(t *testing.T) {
	ts, _ := forumServer(t)
	l := ts.forumList()
	if !l.Reset || len(l.Items) != 1 {
		t.Fatalf("the dummy region has one posko, so one forum: %+v", l)
	}
	f := l.Items[0]
	if f.ID != officialPosko || f.PoskoID != "shl-posko-1" || f.Region != forumRegion || f.Status != "open" ||
		!strings.HasPrefix(f.Name, "Posko Relawan 1") || f.Address == "" || f.Lat == 0 || f.Lng == 0 {
		t.Fatalf("forum must say which posko, where, and at what mark: %+v", f)
	}
	if code := ts.call("GET", "/api/regions/nowhere/forums", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("unknown region: HTTP %d", code)
	}
}

func TestPoskoForumChat(t *testing.T) {
	ts, _ := forumServer(t)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()

	if code, _ := ts.postForumMessage(nil, officialPosko, "client-0001", "halo"); code != http.StatusUnauthorized {
		t.Fatalf("an unsigned post: HTTP %d", code)
	}
	code, m := ts.postForumMessage(a, officialPosko, "client-0001", "Butuh obat batuk di sini")
	if code != http.StatusCreated || m.Text != "Butuh obat batuk di sini" || m.Tag == "" {
		t.Fatalf("post: HTTP %d %+v", code, m)
	}
	if code, again := ts.postForumMessage(a, officialPosko, "client-0001", "lain"); code != http.StatusCreated || again.ID != m.ID {
		t.Fatalf("a retry with the same client id: HTTP %d %+v", code, again)
	}
	ts.call("POST", "/api/forums/"+officialPosko+"/messages",
		map[string]any{"client_id": "client-0002", "display_name": "Sari", "text": "Kami kirim dari Posko B"}, b, nil)

	var page forumPageJSON
	if code := ts.call("GET", "/api/forums/"+officialPosko+"/messages", nil, nil, &page); code != http.StatusOK ||
		len(page.Items) != 2 || page.Items[1].Name != "Sari" || page.Items[0].Text != "Butuh obat batuk di sini" {
		t.Fatalf("anyone reads without signing: HTTP %d %+v", code, page)
	}
	if code := ts.call("GET", "/api/forums/"+officialPosko+"/messages?after="+itoa(page.Items[0].ID), nil, nil, &page); code != http.StatusOK ||
		len(page.Items) != 1 {
		t.Fatalf("after cursor: HTTP %d %+v", code, page)
	}
	if code, e := ts.errorCode("GET", "/api/forums/"+officialPosko+"/messages?limit=0", nil, nil); code != http.StatusBadRequest || e != "bad_limit" {
		t.Fatalf("bad limit: HTTP %d %q", code, e)
	}
	if code, e := ts.errorCode("GET", "/api/forums/"+forumRegion+":nope/messages", nil, nil); code != http.StatusNotFound || e != "forum_not_found" {
		t.Fatalf("unknown forum: HTTP %d %q", code, e)
	}
	if code, e := ts.errorCode("POST", "/api/forums/"+officialPosko+"/messages", map[string]any{"client_id": "client-0003", "text": " "}, a); code != http.StatusBadRequest || e != "bad_message" {
		t.Fatalf("empty text: HTTP %d %q", code, e)
	}
}

func itoa(n int64) string {
	b := []byte{}
	if n == 0 {
		return "0"
	}
	for ; n > 0; n /= 10 {
		b = append([]byte{byte('0' + n%10)}, b...)
	}
	return string(b)
}

func TestCommunityPoskoGetsAForumAndLosesItOnArchive(t *testing.T) {
	ts, clock := forumServer(t)
	member, _ := ts.newDevice()
	var group groups.Group
	if code := ts.call(http.MethodPost, "/api/groups", map[string]string{"name": "Relawan"}, member, &group); code != http.StatusCreated {
		t.Fatalf("create group: %d", code)
	}
	lat, lng := -7.61, 110.43
	proposal := community.Proposal{
		RequestID: "eaa5ff7d-27b2-4cdf-9058-e4a519be6826", RegionSlug: forumRegion,
		Name: "Balai Warga Utara", Kind: "posko", Address: "Jl. Utara 1", Lat: &lat, Lng: &lng,
		Details: community.Details{Description: "Dapur umum", Needs: "Beras dan selimut", Capacity: 40},
	}
	var site community.Shelter
	groupPath := "/api/groups/" + group.ID + "/shelters"
	if code := ts.call(http.MethodPost, groupPath, proposal, member, &site); code != http.StatusOK {
		t.Fatalf("submit posko: %d", code)
	}

	clock.advance(forum.SyncEvery + time.Second)
	if l := ts.forumList(); len(l.Items) != 1 {
		t.Fatalf("a pending posko has no forum yet: %+v", l.Items)
	}
	if _, err := ts.sites.Publish(context.Background(), site.ID); err != nil {
		t.Fatal(err)
	}
	clock.advance(forum.SyncEvery + time.Second)
	l := ts.forumList()
	if len(l.Items) != 2 {
		t.Fatalf("a published posko gets its own forum: %+v", l.Items)
	}
	var mine forumJSON
	for _, f := range l.Items {
		if f.PoskoID == site.ID {
			mine = f
		}
	}
	if mine.Name != "Balai Warga Utara" || mine.Needs != "Beras dan selimut" || mine.Description != "Dapur umum" ||
		mine.Address != "Jl. Utara 1" || mine.Lat != lat || mine.Lng != lng {
		t.Fatalf("forum copies the posko: %+v", mine)
	}

	member2, _ := ts.newDevice()
	if code, _ := ts.postForumMessage(member2, mine.ID, "client-0001", "Kami siap kirim beras"); code != http.StatusCreated {
		t.Fatalf("post to community forum: HTTP %d", code)
	}

	changed := community.Details{Description: "Dapur umum", Needs: "Popok bayi", Capacity: 40}
	if code := ts.call(http.MethodPut, groupPath+"/"+site.ID, changed, member, nil); code != http.StatusOK {
		t.Fatalf("update needs: %d", code)
	}
	clock.advance(forum.SyncEvery + time.Second)
	var delta forumListJSON
	ts.call("GET", "/api/regions/"+forumRegion+"/forums?since="+itoa(l.Cursor), nil, nil, &delta)
	if len(delta.Items) != 1 || delta.Items[0].Needs != "Popok bayi" || delta.Items[0].MessageCount != 1 {
		t.Fatalf("new needs arrive as a delta: %+v", delta)
	}

	if code := ts.call(http.MethodPost, groupPath+"/"+site.ID+"/archive", nil, member, nil); code != http.StatusOK {
		t.Fatalf("archive: %d", code)
	}
	clock.advance(forum.SyncEvery + time.Second)
	var removed forumListJSON
	ts.call("GET", "/api/regions/"+forumRegion+"/forums?since="+itoa(delta.Cursor), nil, nil, &removed)
	if len(removed.Removed) != 1 || removed.Removed[0] != mine.ID {
		t.Fatalf("an archived posko closes its forum: %+v", removed)
	}
	if code, e := ts.errorCode("POST", "/api/forums/"+mine.ID+"/messages", map[string]any{"client_id": "client-0002", "text": "halo"}, member2); code != http.StatusConflict || e != "forum_closed" {
		t.Fatalf("post to a closed forum: HTTP %d %q", code, e)
	}
	var page forumPageJSON
	if code := ts.call("GET", "/api/forums/"+mine.ID+"/messages", nil, nil, &page); code != http.StatusOK || len(page.Items) != 1 {
		t.Fatalf("history stays readable: HTTP %d %+v", code, page)
	}
}

func TestOnlyPoskoForumsExist(t *testing.T) {
	ts, _ := forumServer(t)
	a, _ := ts.newDevice()
	var g groups.Group
	ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga"}, a, &g)

	gone := []struct{ method, path string }{
		{"POST", "/api/regions/" + forumRegion + "/forums"},
		{"POST", "/api/forums/" + officialPosko + "/close"},
		{"GET", "/api/groups/" + g.ID + "/messages"},
		{"POST", "/api/groups/" + g.ID + "/messages"},
		{"GET", "/api/groups/" + g.ID + "/keys"},
		{"POST", "/api/groups/" + g.ID + "/keys"},
		{"PUT", "/api/devices/me/enc-key"},
	}
	for _, e := range gone {
		code := ts.call(e.method, e.path, map[string]any{}, a, nil)
		if code != http.StatusNotFound && code != http.StatusMethodNotAllowed {
			t.Errorf("%s %s must not exist: HTTP %d", e.method, e.path, code)
		}
	}
}
