package routes

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"database/sql"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/seal"
)

const forumRegion = "magelang-sleman"

type forumClock struct{ unix atomic.Int64 }

func (c *forumClock) now() time.Time          { return time.Unix(c.unix.Load(), 0) }
func (c *forumClock) advance(d time.Duration) { c.unix.Add(int64(d / time.Second)) }

type forumJSON struct {
	ID           string  `json:"id"`
	Region       string  `json:"region"`
	Title        string  `json:"title"`
	Description  string  `json:"description"`
	Address      string  `json:"address"`
	Lat          float64 `json:"lat"`
	Lng          float64 `json:"lng"`
	Status       string  `json:"status"`
	CreatedAt    int64   `json:"created_at"`
	UpdatedAt    int64   `json:"updated_at"`
	MessageCount int     `json:"message_count"`
	Mine         bool    `json:"mine"`
}

type forumListJSON struct {
	Cursor  int64       `json:"cursor"`
	Reset   bool        `json:"reset"`
	Items   []forumJSON `json:"items"`
	Removed []string    `json:"removed"`
	More    bool        `json:"more"`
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

// forumServer starts a server whose forum store uses a fake clock and a known
// server key, so tests can move time and open the sealed bodies.
func forumServer(t *testing.T) (*testServer, *forumClock, *seal.Sealer) {
	t.Helper()
	clock := &forumClock{}
	clock.unix.Store(time.Now().Unix())
	sl, err := seal.New(bytes.Repeat([]byte{5}, 32))
	if err != nil {
		t.Fatal(err)
	}
	ts := newTestServer(t, false, func(d *Deps) {
		d.Seal = sl
		d.Forum = forum.NewStore(d.DB, d.Regions, sl)
		d.Forum.Now = clock.now
	})
	return ts, clock, sl
}

func forumBody(title string) map[string]any {
	return map[string]any{"title": title, "lat": -7.6, "lng": 110.4}
}

func (ts *testServer) createForum(key *ecdsa.PrivateKey, title string) forumJSON {
	ts.t.Helper()
	var f forumJSON
	if code := ts.call("POST", "/api/regions/"+forumRegion+"/forums", forumBody(title), key, &f); code != http.StatusCreated {
		ts.t.Fatalf("create forum %q: HTTP %d", title, code)
	}
	return f
}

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

func TestForumCreateOverHTTP(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, aID := ts.newDevice()
	// Every create attempt counts against the limit of 10 per hour, valid or
	// not, so the invalid bodies come from another device.
	probe, _ := ts.newDevice()
	path := "/api/regions/" + forumRegion + "/forums"

	if code := ts.call("POST", path, forumBody("Posko Dukuh"), nil, nil); code != http.StatusUnauthorized {
		t.Fatalf("unsigned create: HTTP %d", code)
	}
	unknown := forumUnregisteredKey(t)
	if code := ts.call("POST", path, forumBody("Posko Dukuh"), unknown, nil); code != http.StatusUnauthorized {
		t.Fatalf("unregistered device: HTTP %d", code)
	}

	for name, tc := range map[string]struct {
		body map[string]any
		code int
		err  string
	}{
		"short title": {forumBody("ab"), 400, "bad_forum"},
		"long title":  {forumBody(strings.Repeat("a", 81)), 400, "bad_forum"},
		"long desc": {map[string]any{"title": "Posko", "lat": -7.6, "lng": 110.4,
			"description": strings.Repeat("a", 501)}, 400, "bad_forum"},
		"long address": {map[string]any{"title": "Posko", "lat": -7.6, "lng": 110.4,
			"address": strings.Repeat("a", 161)}, 400, "bad_forum"},
		"outside region": {map[string]any{"title": "Posko", "lat": -6.2, "lng": 106.8}, 400, "out_of_region"},
		"no coordinates": {map[string]any{"title": "Posko"}, 400, "out_of_region"},
		"unknown field":  {map[string]any{"title": "Posko", "lat": -7.6, "lng": 110.4, "device_id": "x"}, 400, "bad_body"},
		"bad request id": {map[string]any{"title": "Posko", "lat": -7.6, "lng": 110.4, "request_id": "x"}, 400, "bad_forum"},
	} {
		if code, e := ts.errorCode("POST", path, tc.body, probe); code != tc.code || e != tc.err {
			t.Errorf("%s: HTTP %d %q, want %d %q", name, code, e, tc.code, tc.err)
		}
	}
	if code, e := ts.errorCode("POST", "/api/regions/nowhere/forums", forumBody("Posko"), probe); code != 404 || e != "region_not_found" {
		t.Errorf("unknown region: HTTP %d %q", code, e)
	}

	body := map[string]any{
		"title": "Posko Dukuh", "lat": -7.6, "lng": 110.4, "description": "Dekat balai desa",
		"address": "Jl. Raya 1", "request_id": "req-00000001",
	}
	var raw map[string]any
	if code := ts.call("POST", path, body, a, &raw); code != http.StatusCreated {
		t.Fatalf("create: HTTP %d", code)
	}
	want := []string{"id", "region", "title", "description", "address", "lat", "lng", "status",
		"created_at", "updated_at", "message_count", "mine"}
	if len(raw) != len(want) {
		t.Fatalf("forum keys = %v, want exactly %v", raw, want)
	}
	for _, k := range want {
		if _, ok := raw[k]; !ok {
			t.Fatalf("forum is missing %q: %v", k, raw)
		}
	}
	encoded, _ := json.Marshal(raw)
	if strings.Contains(string(encoded), aID) {
		t.Fatalf("creator device ID leaked: %s", encoded)
	}
	if raw["status"] != "open" || raw["mine"] != true || raw["region"] != forumRegion || raw["message_count"] != float64(0) ||
		raw["title"] != "Posko Dukuh" || raw["description"] != "Dekat balai desa" || raw["address"] != "Jl. Raya 1" {
		t.Fatalf("forum = %v", raw)
	}

	var again forumJSON
	if code := ts.call("POST", path, body, a, &again); code != http.StatusCreated || again.ID != raw["id"] {
		t.Fatalf("retry with the same request_id: HTTP %d %+v", code, again)
	}
	var list forumListJSON
	ts.call("GET", path, nil, nil, &list)
	if len(list.Items) != 1 {
		t.Fatalf("a retry must not create a second forum: %+v", list)
	}
}

func TestForumOpenLimitOverHTTP(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, _ := ts.newDevice()
	var first forumJSON
	for i := 0; i < 3; i++ {
		f := ts.createForum(a, fmt.Sprintf("Forum %d", i))
		if i == 0 {
			first = f
		}
	}
	if code, e := ts.errorCode("POST", "/api/regions/"+forumRegion+"/forums", forumBody("Keempat"), a); code != 409 || e != "too_many_open_forums" {
		t.Fatalf("fourth open forum: HTTP %d %q", code, e)
	}
	ts.call("POST", "/api/forums/"+first.ID+"/close", nil, a, nil)
	ts.createForum(a, "Setelah menutup")
}

func TestForumPublicReadAndMine(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()
	path := "/api/regions/" + forumRegion + "/forums"

	if code := ts.call("GET", path, nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("no forums yet: HTTP %d", code)
	}
	mine := ts.createForum(a, "Milik A")
	ts.createForum(b, "Milik B")

	var anon forumListJSON
	if code := ts.call("GET", path, nil, nil, &anon); code != http.StatusOK || !anon.Reset || len(anon.Items) != 2 || len(anon.Removed) != 0 {
		t.Fatalf("anonymous list: HTTP %d %+v", code, anon)
	}
	for _, f := range anon.Items {
		if f.Mine {
			t.Fatalf("anonymous reads never get mine: %+v", f)
		}
	}
	var signed forumListJSON
	ts.call("GET", path, nil, a, &signed)
	for _, f := range signed.Items {
		if f.Mine != (f.ID == mine.ID) {
			t.Fatalf("mine flag wrong for %+v", f)
		}
	}
	if code := ts.call("GET", path+"?since=0", nil, nil, nil); code != http.StatusOK {
		t.Fatalf("since=0 is a full list: HTTP %d", code)
	}
	if code := ts.call("GET", fmt.Sprintf("%s?since=%d", path, anon.Cursor), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("since the current cursor: HTTP %d", code)
	}
	for _, bad := range []string{"-1", "abc", "1.5"} {
		if code, e := ts.errorCode("GET", path+"?since="+bad, nil, nil); code != 400 || e != "bad_cursor" {
			t.Fatalf("since=%s: HTTP %d %q", bad, code, e)
		}
	}
	if code := ts.call("GET", "/api/regions/nowhere/forums", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("unknown region: HTTP %d", code)
	}

	// A broken signature on a public read is ignored, not rejected.
	req, _ := http.NewRequest("GET", ts.URL+path, nil)
	if err := auth.SignRequest(req, nil, a, time.Now().Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("bad signature on a public read: HTTP %d", resp.StatusCode)
	}
}

func TestForumCloseOverHTTP(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()
	f := ts.createForum(a, "Posko Dukuh")
	list := "/api/regions/" + forumRegion + "/forums"
	var before forumListJSON
	ts.call("GET", list, nil, nil, &before)

	closePath := "/api/forums/" + f.ID + "/close"
	if code := ts.call("POST", closePath, nil, nil, nil); code != http.StatusUnauthorized {
		t.Fatalf("unsigned close: HTTP %d", code)
	}
	if code, e := ts.errorCode("POST", closePath, nil, b); code != 403 || e != "not_forum_owner" {
		t.Fatalf("close by another device: HTTP %d %q", code, e)
	}
	if code, e := ts.errorCode("POST", "/api/forums/nope/close", nil, a); code != 404 || e != "forum_not_found" {
		t.Fatalf("close unknown forum: HTTP %d %q", code, e)
	}
	ts.postForumMessage(b, f.ID, "msg-000001", "sebelum ditutup")

	var closed forumJSON
	if code := ts.call("POST", closePath, nil, a, &closed); code != http.StatusOK || closed.Status != "closed" || !closed.Mine {
		t.Fatalf("close: HTTP %d %+v", code, closed)
	}
	var again forumJSON
	if code := ts.call("POST", closePath, nil, a, &again); code != http.StatusOK || again.Status != "closed" {
		t.Fatalf("close twice: HTTP %d %+v", code, again)
	}

	// The removal reaches clients through the cursor.
	var delta forumListJSON
	if code := ts.call("GET", fmt.Sprintf("%s?since=%d", list, before.Cursor), nil, nil, &delta); code != http.StatusOK ||
		len(delta.Items) != 0 || len(delta.Removed) != 1 || delta.Removed[0] != f.ID {
		t.Fatalf("removal: HTTP %d %+v", code, delta)
	}
	if code := ts.call("GET", list, nil, nil, nil); code != http.StatusOK {
		t.Fatalf("full list after the close: HTTP %d", code)
	}
	var full forumListJSON
	ts.call("GET", list, nil, nil, &full)
	if len(full.Items) != 0 {
		t.Fatalf("a closed forum is not in the open list: %+v", full)
	}

	// Closed means read-only, for everyone, including the creator.
	for _, key := range []*ecdsa.PrivateKey{a, b} {
		if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages",
			map[string]any{"client_id": "msg-000002", "text": "terlambat"}, key); code != 409 || e != "forum_closed" {
			t.Fatalf("post to closed forum: HTTP %d %q", code, e)
		}
	}
	var page forumPageJSON
	if code := ts.call("GET", "/api/forums/"+f.ID+"/messages", nil, nil, &page); code != http.StatusOK ||
		len(page.Items) != 1 || page.Items[0].Text != "sebelum ditutup" {
		t.Fatalf("archive of a closed forum: HTTP %d %+v", code, page)
	}
}

func TestForumMessagesOverHTTP(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, aID := ts.newDevice()
	b, bID := ts.newDevice()
	f := ts.createForum(a, "Posko Dukuh")
	msgs := "/api/forums/" + f.ID + "/messages"

	if code := ts.call("POST", msgs, map[string]any{"client_id": "msg-000001", "text": "halo"}, nil, nil); code != http.StatusUnauthorized {
		t.Fatalf("unsigned post: HTTP %d", code)
	}
	if code := ts.call("POST", msgs, map[string]any{"client_id": "msg-000001", "text": "halo"}, forumUnregisteredKey(t), nil); code != http.StatusUnauthorized {
		t.Fatalf("unregistered post: HTTP %d", code)
	}
	if code := ts.call("GET", msgs, nil, nil, nil); code != http.StatusOK {
		t.Fatalf("anonymous read of an empty forum: HTTP %d", code)
	}

	// Anyone can write: neither of them joined anything.
	var raw map[string]any
	if code := ts.call("POST", msgs, map[string]any{"client_id": "msg-000001", "text": "  Ada air bersih?  "}, b, &raw); code != http.StatusCreated {
		t.Fatalf("post: HTTP %d", code)
	}
	if len(raw) != 5 || raw["text"] != "Ada air bersih?" || raw["name"] != "Warga-"+strings.ToUpper(bID[:4]) ||
		raw["tag"] != strings.ToUpper(bID[:4]) || raw["id"] == nil || raw["created_at"] == nil {
		t.Fatalf("message = %v", raw)
	}
	var named forumMessageJSON
	if code := ts.call("POST", msgs, map[string]any{"client_id": "msg-000002", "display_name": "Pak Budi", "text": "Ada"}, a, &named); code != http.StatusCreated ||
		named.Name != "Pak Budi" || named.Tag != strings.ToUpper(aID[:4]) {
		t.Fatalf("named post: HTTP %d %+v", code, named)
	}

	var page forumPageJSON
	if code := ts.call("GET", msgs, nil, nil, &page); code != http.StatusOK || len(page.Items) != 2 || page.More {
		t.Fatalf("public list: HTTP %d %+v", code, page)
	}
	encoded, _ := json.Marshal(page)
	if strings.Contains(string(encoded), aID) || strings.Contains(string(encoded), bID) {
		t.Fatalf("full device ID leaked: %s", encoded)
	}
	var list forumListJSON
	ts.call("GET", "/api/regions/"+forumRegion+"/forums", nil, nil, &list)
	if list.Items[0].MessageCount != 2 {
		t.Fatalf("message_count = %d", list.Items[0].MessageCount)
	}

	// Paging.
	var first, rest forumPageJSON
	ts.call("GET", msgs+"?limit=1", nil, nil, &first)
	ts.call("GET", fmt.Sprintf("%s?after=%d&limit=100", msgs, first.Items[0].ID), nil, nil, &rest)
	if len(first.Items) != 1 || !first.More || len(rest.Items) != 1 || rest.More || rest.Items[0].ID != page.Items[1].ID {
		t.Fatalf("paging: %+v %+v", first, rest)
	}
	for _, bad := range []string{"limit=0", "limit=-1", "limit=abc", "after=-1", "after=x"} {
		if code := ts.call("GET", msgs+"?"+bad, nil, nil, nil); code != http.StatusBadRequest {
			t.Errorf("%s: HTTP %d, want 400", bad, code)
		}
	}
	if code := ts.call("GET", msgs+"?limit=100000", nil, nil, nil); code != http.StatusOK {
		t.Fatalf("a large limit is clamped: HTTP %d", code)
	}
	if code := ts.call("GET", "/api/forums/nope/messages", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("read unknown forum: HTTP %d", code)
	}
	if code, e := ts.errorCode("POST", "/api/forums/nope/messages", map[string]any{"client_id": "msg-000009", "text": "halo"}, a); code != 404 || e != "forum_not_found" {
		t.Fatalf("write unknown forum: HTTP %d %q", code, e)
	}

	// Dedupe by client_id: a retry returns the stored message.
	var dup forumMessageJSON
	if code := ts.call("POST", msgs, map[string]any{"client_id": "msg-000001", "text": "Ada air bersih?"}, b, &dup); code != http.StatusCreated || dup.ID != page.Items[0].ID {
		t.Fatalf("retry: HTTP %d %+v", code, dup)
	}
	ts.call("GET", msgs, nil, nil, &page)
	if len(page.Items) != 2 {
		t.Fatalf("a retry must not add a message: %+v", page)
	}

	for name, body := range map[string]map[string]any{
		"empty":        {"client_id": "msg-000011", "text": "  "},
		"too long":     {"client_id": "msg-000011", "text": strings.Repeat("a", 501)},
		"control":      {"client_id": "msg-000011", "text": "a\u0007b"},
		"newline":      {"client_id": "msg-000011", "text": "a\nb"},
		"long name":    {"client_id": "msg-000011", "text": "halo", "display_name": strings.Repeat("a", 25)},
		"no client id": {"text": "halo"},
		"unknown":      {"client_id": "msg-000011", "text": "halo", "sender": "x"},
	} {
		code, e := ts.errorCode("POST", msgs, body, b)
		want := "bad_message"
		if name == "unknown" {
			want = "bad_body"
		}
		if code != 400 || e != want {
			t.Errorf("%s: HTTP %d %q, want 400 %q", name, code, e, want)
		}
	}
}

func TestForumMessagesSealedInDatabase(t *testing.T) {
	var db *sql.DB
	ts := newTestServer(t, false, func(d *Deps) {
		sl, _ := seal.New(bytes.Repeat([]byte{5}, 32))
		d.Seal = sl
		db = d.DB
	})
	a, _ := ts.newDevice()
	f := ts.createForum(a, "Posko Dukuh")
	secret := "Teks-Rahasia-Warga-98765"
	if code, _ := ts.postForumMessage(a, f.ID, "msg-000001", secret); code != http.StatusCreated {
		t.Fatalf("post: HTTP %d", code)
	}
	// The raw column holds no plain text, but the API reads it back.
	var raw []byte
	if err := db.QueryRow(`SELECT body FROM forum_messages`).Scan(&raw); err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(raw, []byte(secret)) || bytes.Contains(raw, []byte("Warga-")) {
		t.Fatalf("message stored in plain text: %q", raw)
	}
	var plain int
	db.QueryRow(`SELECT COUNT(*) FROM forum_messages WHERE instr(CAST(body AS TEXT), ?) > 0`, "Rahasia").Scan(&plain)
	if plain != 0 {
		t.Fatal("body contains the text")
	}
	var page forumPageJSON
	ts.call("GET", "/api/forums/"+f.ID+"/messages", nil, nil, &page)
	if len(page.Items) != 1 || page.Items[0].Text != secret {
		t.Fatalf("read back: %+v", page)
	}
}

func TestForumMessageRateLimits(t *testing.T) {
	ts, clock, _ := forumServer(t)
	a, _ := ts.newDevice()
	f := ts.createForum(a, "Ramai")

	// Identical text from one device within 10 seconds.
	if code, _ := ts.postForumMessage(a, f.ID, "msg-000001", "Tolong"); code != http.StatusCreated {
		t.Fatalf("first: HTTP %d", code)
	}
	if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages", map[string]any{"client_id": "msg-000002", "text": "tolong"}, a); code != 429 || e != "duplicate_text" {
		t.Fatalf("same text again: HTTP %d %q", code, e)
	}
	clock.advance(11 * time.Second)
	if code, _ := ts.postForumMessage(a, f.ID, "msg-000003", "Tolong"); code != http.StatusCreated {
		t.Fatalf("same text after the window: HTTP %d", code)
	}

	// 20 messages per minute per device. Every attempt counts, also the
	// rejected duplicate above, so 3 are used and 17 more fit.
	for i := 0; i < 17; i++ {
		if code, _ := ts.postForumMessage(a, f.ID, fmt.Sprintf("msg-b-%04d", i), fmt.Sprintf("pesan %d", i)); code != http.StatusCreated {
			t.Fatalf("message %d: HTTP %d", i, code)
		}
	}
	if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages", map[string]any{"client_id": "msg-c-0001", "text": "satu lagi"}, a); code != 429 || e != "rate_limited" {
		t.Fatalf("over the device limit: HTTP %d %q", code, e)
	}
	// Another device is unaffected.
	b, _ := ts.newDevice()
	if code, _ := ts.postForumMessage(b, f.ID, "msg-000001", "halo dari b"); code != http.StatusCreated {
		t.Fatalf("other device: HTTP %d", code)
	}
}

func TestForumIPLimits(t *testing.T) {
	ts, _, _ := forumServer(t)
	var keys []*ecdsa.PrivateKey
	for i := 0; i < 8; i++ {
		k, _ := ts.newDevice()
		keys = append(keys, k)
	}

	// 30 creations per hour per IP. Invalid bodies count too, and each device
	// stays under its own limit of 10. One attempt is the forum used below.
	f := ts.createForum(keys[5], "Ramai")
	path := "/api/regions/" + forumRegion + "/forums"
	for i := 0; i < 29; i++ {
		if code, _ := ts.errorCode("POST", path, forumBody("ab"), keys[i/9]); code != 400 {
			t.Fatalf("attempt %d: HTTP %d, want 400", i, code)
		}
	}
	if code, e := ts.errorCode("POST", path, forumBody("ab"), keys[4]); code != 429 || e != "rate_limited" {
		t.Fatalf("31st creation attempt from one IP: HTTP %d %q", code, e)
	}

	// 120 messages per minute per IP, 18 per device.
	msgs := "/api/forums/" + f.ID + "/messages"
	count := 0
	for count < 120 {
		for _, k := range keys[:7] {
			if count == 120 {
				break
			}
			if code, _ := ts.errorCode("POST", msgs, map[string]any{"client_id": "msg-000001", "text": " "}, k); code != 400 {
				t.Fatalf("attempt %d: HTTP %d, want 400", count, code)
			}
			count++
		}
	}
	if code, e := ts.errorCode("POST", msgs, map[string]any{"client_id": "msg-000001", "text": " "}, keys[7]); code != 429 || e != "rate_limited" {
		t.Fatalf("121st message attempt from one IP: HTTP %d %q", code, e)
	}
}

func TestForumRetentionOverHTTP(t *testing.T) {
	ts, clock, _ := forumServer(t)
	a, _ := ts.newDevice()
	f := ts.createForum(a, "Sepi")

	clock.advance(forum.IdleClose + time.Hour)
	var list forumListJSON
	if code := ts.call("GET", "/api/regions/"+forumRegion+"/forums", nil, nil, &list); code != http.StatusOK || len(list.Items) != 0 {
		t.Fatalf("idle forum must leave the open list: HTTP %d %+v", code, list)
	}
	if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages", map[string]any{"client_id": "msg-000001", "text": "halo"}, a); code != 409 || e != "forum_closed" {
		t.Fatalf("post to an idle forum: HTTP %d %q", code, e)
	}
	if code := ts.call("GET", "/api/forums/"+f.ID+"/messages", nil, nil, nil); code != http.StatusOK {
		t.Fatalf("archive: HTTP %d", code)
	}
	clock.advance(forum.ClosedRetain + time.Hour)
	if code := ts.call("GET", "/api/forums/"+f.ID+"/messages", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("archive after retention: HTTP %d", code)
	}
}

func forumUnregisteredKey(t *testing.T) *ecdsa.PrivateKey {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return k
}

func TestForumRejectsInvisibleText(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, _ := ts.newDevice()
	path := "/api/regions/" + forumRegion + "/forums"
	if code, e := ts.errorCode("POST", path, forumBody("\u2800\u2800\u2800"), a); code != 400 || e != "bad_forum" {
		t.Fatalf("invisible title: HTTP %d %q", code, e)
	}
	f := ts.createForum(a, "Posko Dukuh")
	for _, text := range []string{"\u3164", "a\u2028b"} {
		body := map[string]any{"client_id": "msg-000001", "text": text}
		if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages", body, a); code != 400 || e != "bad_message" {
			t.Fatalf("message %q: HTTP %d %q", text, code, e)
		}
	}
}

func TestOversizedBodyIsBadBodyNot413(t *testing.T) {
	ts, _, _ := forumServer(t)
	a, _ := ts.newDevice()
	f := ts.createForum(a, "Posko Dukuh")
	big := map[string]any{"client_id": "msg-000001", "text": strings.Repeat("a", 70<<10)}
	if code, e := ts.errorCode("POST", "/api/forums/"+f.ID+"/messages", big, a); code != 400 || e != "bad_body" {
		t.Fatalf("oversized signed body: HTTP %d %q", code, e)
	}
}
