package routes

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

type syncBody struct {
	Alerts *struct {
		Cursor int64           `json:"cursor"`
		Items  []alerts.Signed `json:"items"`
		More   bool            `json:"more"`
	} `json:"alerts"`
	Magma *struct {
		Version string        `json:"version"`
		Status  *magma.Status `json:"status"`
	} `json:"magma"`
	Closures *closures.Delta `json:"closures"`
	Forums   *forum.Delta    `json:"forums"`
	Pack     *region.Pack    `json:"pack"`
	Tiles    *struct {
		Version   string `json:"version"`
		URL       string `json:"url"`
		SizeBytes int64  `json:"size_bytes"`
	} `json:"tiles"`
}

func syncPath(v url.Values) string {
	return "/api/regions/magelang-sleman/sync?" + v.Encode()
}

func TestSyncPublicParts(t *testing.T) {
	ts := newTestServer(t, true)

	var first syncBody
	if code := ts.call("GET", syncPath(nil), nil, nil, &first); code != http.StatusOK {
		t.Fatalf("first sync: HTTP %d", code)
	}
	if first.Pack == nil || first.Pack.Region == nil || len(first.Pack.Shelters) == 0 {
		t.Fatalf("first sync must carry the full pack: %+v", first.Pack)
	}
	if first.Tiles == nil || first.Tiles.SizeBytes != 1000 || first.Tiles.URL != "/tiles/magelang-sleman.mbtiles" {
		t.Fatalf("tiles = %+v", first.Tiles)
	}
	if first.Magma != nil || first.Alerts != nil {
		t.Fatalf("no MAGMA snapshot and no alerts: nothing to send: %+v", first)
	}

	same := url.Values{"pack": {first.Pack.DataVersion}, "tiles": {first.Tiles.Version}}
	if code := ts.call("GET", syncPath(same), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("nothing changed: HTTP %d, want 204", code)
	}

	var onlyTiles syncBody
	ts.call("GET", syncPath(url.Values{"pack": {first.Pack.DataVersion}, "tiles": {"1"}}), nil, nil, &onlyTiles)
	if onlyTiles.Pack != nil || onlyTiles.Tiles == nil {
		t.Fatalf("only tiles changed: %+v", onlyTiles)
	}

	if code := ts.call("GET", syncPath(url.Values{"alerts": {"-1"}}), nil, nil, nil); code != http.StatusBadRequest {
		t.Fatalf("bad cursor: HTTP %d", code)
	}
	if code := ts.call("GET", "/api/regions/nowhere/sync", nil, nil, nil); code != http.StatusNotFound {
		t.Fatalf("unknown region: HTTP %d", code)
	}
}

func TestSyncHazardParts(t *testing.T) {
	var cache *magma.Cache
	ts := newTestServer(t, false, func(d *Deps) {
		cache = magma.NewCache(d.DB)
		d.Magma = &magma.Aggregator{Cache: cache, Now: time.Now}
	})
	ctx := context.Background()
	putStatus := func(level int, fetched time.Time) {
		st := magma.Status{FetchedAt: fetched, ExpiresAt: fetched.Add(time.Hour), Source: magma.Source,
			VolcanoLevels: []magma.VolcanoLevel{{Code: "MER", Name: "Merapi", Level: level}}}
		b, _ := json.Marshal(st)
		if err := cache.Put(ctx, "status", b, fetched.Add(time.Hour), fetched.Add(24*time.Hour)); err != nil {
			t.Fatal(err)
		}
	}
	putStatus(3, time.Now())
	ts.alerts.Add(ctx, alerts.Alert{Kind: "volcano_level", Code: "MER", From: 2, To: 3})

	var first syncBody
	if code := ts.call("GET", syncPath(nil), nil, nil, &first); code != http.StatusOK {
		t.Fatalf("unsigned sync: HTTP %d", code)
	}
	if first.Magma == nil || first.Magma.Status.VolcanoLevels[0].Level != 3 {
		t.Fatalf("magma part: %+v", first)
	}
	if first.Alerts == nil || len(first.Alerts.Items) != 1 || first.Alerts.More {
		t.Fatalf("alerts part: %+v", first.Alerts)
	}

	have := url.Values{
		"pack":   {first.Pack.DataVersion},
		"magma":  {first.Magma.Version},
		"alerts": {strconv.FormatInt(first.Alerts.Cursor, 10)},
	}

	putStatus(3, time.Now().Add(time.Minute))
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("unchanged content after a new poll: HTTP %d, want 204", code)
	}

	putStatus(4, time.Now().Add(2*time.Minute))
	var changed syncBody
	ts.call("GET", syncPath(have), nil, nil, &changed)
	if changed.Pack != nil || changed.Alerts != nil || changed.Magma == nil || changed.Magma.Status.VolcanoLevels[0].Level != 4 {
		t.Fatalf("only magma changed: %+v", changed)
	}
}

func TestSyncIgnoresSignature(t *testing.T) {
	ts := newTestServer(t, false)
	device, _ := ts.newDevice()
	ts.alerts.Add(context.Background(), alerts.Alert{Kind: "volcano_level", Code: "MER", From: 2, To: 3})

	req, _ := http.NewRequest("GET", ts.URL+syncPath(nil), nil)
	if err := auth.SignRequest(req, nil, device, time.Now().Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var body syncBody
	json.NewDecoder(resp.Body).Decode(&body)
	if resp.StatusCode != http.StatusOK || body.Pack == nil || body.Alerts == nil {
		t.Fatalf("wrong clock: HTTP %d %+v", resp.StatusCode, body)
	}
}

func TestSyncIsGzipped(t *testing.T) {
	ts := newTestServer(t, true)
	client := &http.Client{Transport: &http.Transport{DisableCompression: true}}
	get := func(path, encoding string) (*http.Response, []byte) {
		req, _ := http.NewRequest("GET", ts.URL+path, nil)
		if encoding != "" {
			req.Header.Set("Accept-Encoding", encoding)
		}
		resp, err := client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		return resp, b
	}

	resp, raw := get(syncPath(nil), "gzip")
	if resp.Header.Get("Content-Encoding") != "gzip" || resp.Header.Get("Vary") != "Accept-Encoding" {
		t.Fatalf("sync not gzipped: %v", resp.Header)
	}
	zr, err := gzip.NewReader(bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	var body syncBody
	if err := json.NewDecoder(zr).Decode(&body); err != nil || body.Pack == nil {
		t.Fatalf("decode gzipped sync: %v", err)
	}
	_, plain := get(syncPath(nil), "")
	if len(raw) >= len(plain) {
		t.Fatalf("gzip did not shrink the body: %d >= %d", len(raw), len(plain))
	}

	resp, _ = get("/healthz", "gzip")
	if resp.Header.Get("Content-Encoding") != "" {
		t.Fatal("tiny bodies must stay uncompressed")
	}
	resp, _ = get("/tiles/magelang-sleman.mbtiles", "gzip")
	if resp.Header.Get("Content-Encoding") != "" || resp.Header.Get("Accept-Ranges") != "bytes" {
		t.Fatalf("tiles must pass through: %v", resp.Header)
	}
}

func TestClosuresOverHTTP(t *testing.T) {
	ts := newTestServer(t, false)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()
	report := map[string]any{"lat": -7.6, "lng": 110.4, "kind": "landslide"}

	if code := ts.call("POST", "/api/regions/magelang-sleman/closures", report, nil, nil); code != http.StatusUnauthorized {
		t.Fatalf("unsigned report: HTTP %d", code)
	}
	if code := ts.call("POST", "/api/regions/magelang-sleman/closures", map[string]any{"lat": -7.6, "lng": 110.4, "kind": "meteor"}, a, nil); code != http.StatusBadRequest {
		t.Fatalf("bad kind: HTTP %d", code)
	}

	var first, second struct {
		ID    string `json:"id"`
		State string `json:"state"`
	}
	ts.call("POST", "/api/regions/magelang-sleman/closures", report, a, &first)
	if code := ts.call("GET", "/api/regions/magelang-sleman/closures", nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("pending closure must stay hidden: HTTP %d", code)
	}
	ts.call("POST", "/api/regions/magelang-sleman/closures", report, b, &second)
	if second.ID != first.ID || second.State != "active" {
		t.Fatalf("second report: %+v", second)
	}

	var pack region.Pack
	ts.call("GET", "/api/pack/magelang-sleman", nil, nil, &pack)
	var synced syncBody
	ts.call("GET", syncPath(url.Values{"pack": {pack.DataVersion}}), nil, nil, &synced)
	if synced.Closures == nil || !synced.Closures.Reset || len(synced.Closures.Items) != 1 || synced.Pack != nil {
		t.Fatalf("sync closures: %+v", synced)
	}
	have := url.Values{"pack": {pack.DataVersion}, "closures": {strconv.FormatInt(synced.Closures.Cursor, 10)}}
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("sync after cursor: HTTP %d", code)
	}

	votes := "/api/regions/magelang-sleman/closures/" + first.ID + "/votes"
	if code := ts.call("POST", votes, map[string]any{}, a, nil); code != http.StatusBadRequest {
		t.Fatalf("vote without blocked: HTTP %d", code)
	}
	ts.call("POST", votes, map[string]any{"blocked": false}, a, nil)
	var opened struct {
		State string `json:"state"`
	}
	ts.call("POST", votes, map[string]any{"blocked": false}, b, &opened)
	if opened.State != "open" {
		t.Fatalf("two open votes: %+v", opened)
	}
	var removed syncBody
	ts.call("GET", syncPath(have), nil, nil, &removed)
	if removed.Closures == nil || len(removed.Closures.Removed) != 1 || removed.Closures.Removed[0] != first.ID {
		t.Fatalf("sync removal: %+v", removed.Closures)
	}
	if code := ts.call("POST", "/api/regions/magelang-sleman/closures/nope/votes", map[string]any{"blocked": true}, a, nil); code != http.StatusNotFound {
		t.Fatalf("vote on missing closure: HTTP %d", code)
	}
}

func TestSyncForumsPart(t *testing.T) {
	ts, clock, _ := forumServer(t)
	a, _ := ts.newDevice()
	b, _ := ts.newDevice()

	var first syncBody
	if code := ts.call("GET", syncPath(nil), nil, nil, &first); code != http.StatusOK || first.Forums != nil {
		t.Fatalf("no forum has ever existed: HTTP %d forums=%+v", code, first.Forums)
	}
	pack := url.Values{"pack": {first.Pack.DataVersion}}
	if code := ts.call("GET", syncPath(pack), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("nothing at all changed: HTTP %d, want 204", code)
	}

	one := ts.createForum(a, "Posko Satu")
	var synced syncBody
	if code := ts.call("GET", syncPath(pack), nil, nil, &synced); code != http.StatusOK {
		t.Fatalf("new forum: HTTP %d", code)
	}
	if synced.Pack != nil || synced.Forums == nil || !synced.Forums.Reset || len(synced.Forums.Items) != 1 ||
		synced.Forums.Items[0].ID != one.ID || synced.Forums.Items[0].Mine {
		t.Fatalf("forums part on an empty cursor: %+v", synced.Forums)
	}

	have := url.Values{"pack": {first.Pack.DataVersion}, "forums": {strconv.FormatInt(synced.Forums.Cursor, 10)}}
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("forums unchanged: HTTP %d, want 204", code)
	}

	// A new message alone does not change the forum list.
	ts.postForumMessage(b, one.ID, "msg-000001", "halo")
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("a message must not wake the sync: HTTP %d, want 204", code)
	}

	two := ts.createForum(b, "Posko Dua")
	var changed syncBody
	ts.call("GET", syncPath(have), nil, nil, &changed)
	if changed.Pack != nil || changed.Closures != nil || changed.Forums == nil || changed.Forums.Reset ||
		len(changed.Forums.Items) != 1 || changed.Forums.Items[0].ID != two.ID || len(changed.Forums.Removed) != 0 {
		t.Fatalf("only the new forum: %+v", changed.Forums)
	}
	have.Set("forums", strconv.FormatInt(changed.Forums.Cursor, 10))

	if code := ts.call("POST", "/api/forums/"+one.ID+"/close", nil, a, nil); code != http.StatusOK {
		t.Fatalf("close: HTTP %d", code)
	}
	var removed syncBody
	ts.call("GET", syncPath(have), nil, nil, &removed)
	if removed.Forums == nil || len(removed.Forums.Items) != 0 || len(removed.Forums.Removed) != 1 || removed.Forums.Removed[0] != one.ID {
		t.Fatalf("closed forum must arrive as removed: %+v", removed.Forums)
	}
	have.Set("forums", strconv.FormatInt(removed.Forums.Cursor, 10))
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("after the removal: HTTP %d, want 204", code)
	}

	// A cursor older than the removal notice must reload the whole list.
	stale := url.Values{"pack": {first.Pack.DataVersion}, "forums": {strconv.FormatInt(synced.Forums.Cursor, 10)}}
	clock.advance(forum.RemovalRetain + time.Hour)
	var reset syncBody
	if code := ts.call("GET", syncPath(stale), nil, nil, &reset); code != http.StatusOK {
		t.Fatalf("stale cursor: HTTP %d", code)
	}
	if reset.Forums == nil || !reset.Forums.Reset || len(reset.Forums.Items) != 1 || reset.Forums.Items[0].ID != two.ID ||
		len(reset.Forums.Removed) != 0 {
		t.Fatalf("stale cursor must reset: %+v", reset.Forums)
	}
	have.Set("forums", strconv.FormatInt(reset.Forums.Cursor, 10))
	if code := ts.call("GET", syncPath(have), nil, nil, nil); code != http.StatusNoContent {
		t.Fatalf("after the reset: HTTP %d, want 204", code)
	}

	if code := ts.call("GET", syncPath(url.Values{"forums": {"-1"}}), nil, nil, nil); code != http.StatusBadRequest {
		t.Fatalf("bad forums cursor: HTTP %d", code)
	}
	if code := ts.call("GET", syncPath(url.Values{"forums": {"x"}}), nil, nil, nil); code != http.StatusBadRequest {
		t.Fatalf("bad forums cursor: HTTP %d", code)
	}
}

func TestSyncForumsIdleClose(t *testing.T) {
	ts, clock, _ := forumServer(t)
	a, _ := ts.newDevice()
	f := ts.createForum(a, "Sepi")
	var synced syncBody
	ts.call("GET", syncPath(nil), nil, nil, &synced)
	have := url.Values{"pack": {synced.Pack.DataVersion}, "forums": {strconv.FormatInt(synced.Forums.Cursor, 10)}}

	clock.advance(forum.IdleClose + time.Hour)
	var removed syncBody
	ts.call("GET", syncPath(have), nil, nil, &removed)
	if removed.Forums == nil || len(removed.Forums.Removed) != 1 || removed.Forums.Removed[0] != f.ID {
		t.Fatalf("an idle forum is closed and removed through sync: %+v", removed.Forums)
	}
}
