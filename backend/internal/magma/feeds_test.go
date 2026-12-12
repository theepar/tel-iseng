package magma

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

type feedAPI struct {
	calls map[string]int
	down  bool
}

func (f *feedAPI) Get(_ context.Context, path string, query url.Values) (any, error) {
	f.calls[path]++
	if f.down {
		return nil, errors.New("down")
	}
	var doc any
	body := `{"success":true,"data":{"author":"x","preview":{"token":"t","url":"u"},"remarks":"<p>Awan panas</p>","lat":"` + query.Get("lat") + `"}}`
	err := json.Unmarshal([]byte(body), &doc)
	return doc, err
}

func TestFeedsAreCachedCleanedAndSurviveOutage(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	api := &feedAPI{calls: map[string]int{}}
	a.API = api

	if _, err := a.Feed(ctx, "nope"); !errors.Is(err, ErrUnknownFeed) {
		t.Fatalf("unknown feed: %v", err)
	}
	if _, err := a.Feed(ctx, "vona"); !errors.Is(err, ErrNoData) {
		t.Fatalf("empty feed: %v", err)
	}
	for range 2 {
		if err := a.RefreshFeeds(ctx); err != nil {
			t.Fatal(err)
		}
	}
	for _, f := range feedPaths {
		if api.calls[f.path] != 1 {
			t.Fatalf("%s fetched %d times", f.name, api.calls[f.path])
		}
	}

	api.down = true
	e.now = e.now.Add(48 * time.Hour)
	if err := a.RefreshFeeds(ctx); err != nil {
		t.Fatal(err)
	}
	feed, err := a.Feed(ctx, "vona")
	if err != nil || !feed.Stale {
		t.Fatalf("want stale saved feed, got %+v %v", feed, err)
	}
	got := string(feed.Data)
	if !strings.Contains(got, "Awan panas") || strings.Contains(got, "<p>") || strings.Contains(got, "token") || strings.Contains(got, "author") {
		t.Fatalf("not cleaned: %s", got)
	}
}

type feedPagesAPI struct {
	total int
	calls int
}

func (p *feedPagesAPI) Get(_ context.Context, _ string, query url.Values) (any, error) {
	p.calls++
	page, _ := strconv.Atoi(query.Get("page"))
	var rows []any
	for i := page * 10; i < min(page*10+10, p.total); i++ {
		rows = append(rows, map[string]any{"id": i, "title": "t"})
	}
	return map[string]any{"success": true, "data": map[string]any{"total": p.total, "data": rows}}, nil
}

func TestPagedFeedsAreFetchedCompletely(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	api := &feedPagesAPI{total: 25}
	a.API = api

	doc, err := a.fetchFeed(ctx, "cctv", "/x")
	if err != nil {
		t.Fatal(err)
	}
	if rows, _ := doc.([]any); len(rows) != 25 || api.calls != 3 {
		t.Fatalf("got %d rows in %d calls", len(rows), api.calls)
	}

	api.calls = 0
	if _, err := a.fetchFeed(ctx, "vona", "/x"); err != nil || api.calls != 1 {
		t.Fatalf("vona must stay on the first page: %d calls, %v", api.calls, err)
	}
}

func TestHazardAtCachesByRoundedPointAndSpacesCalls(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	api := &feedAPI{calls: map[string]int{}}
	a.API = api

	first, err := a.HazardAt(ctx, -7.54012, 110.44601)
	if err != nil || !strings.Contains(string(first.Data), `"lat":"-7.540"`) {
		t.Fatalf("first = %+v %v", first, err)
	}
	if _, err := a.HazardAt(ctx, -7.5404, 110.4459); err != nil || api.calls[pathMyLocation] != 1 {
		t.Fatalf("same cell must use cache: %v %v", err, api.calls)
	}
	if _, err := a.HazardAt(ctx, -6.2, 106.8); !errors.Is(err, ErrNoData) || api.calls[pathMyLocation] != 1 {
		t.Fatalf("calls must be spaced: %v %v", err, api.calls)
	}
	e.now = e.now.Add(hazardSpacing + time.Second)
	if _, err := a.HazardAt(ctx, -6.2, 106.8); err != nil || api.calls[pathMyLocation] != 2 {
		t.Fatalf("next cell: %v %v", err, api.calls)
	}
}

type pressAPI struct{ calls map[string]int }

func (p *pressAPI) Get(_ context.Context, path string, _ url.Values) (any, error) {
	p.calls[path]++
	var doc any
	body := `{"data":[{"route":"status-merapi"}]}`
	if path == pathPress+"status-merapi" {
		body = `{"data":{"title":"T","content":"<p>Isi laporan</p>","author":"x"}}`
	}
	err := json.Unmarshal([]byte(body), &doc)
	return doc, err
}

func TestPressServesOnlyListedReleasesAndCaches(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	api := &pressAPI{calls: map[string]int{}}
	a.API = api
	if err := a.RefreshFeeds(ctx); err != nil {
		t.Fatal(err)
	}
	if api.calls[pathPress+"status-merapi"] != 1 {
		t.Fatalf("release must be saved before anyone opens it: %v", api.calls)
	}
	if _, err := a.Press(ctx, "../../login"); !errors.Is(err, ErrUnknownFeed) {
		t.Fatalf("unlisted route: %v", err)
	}
	for range 2 {
		feed, err := a.Press(ctx, "status-merapi")
		if err != nil {
			t.Fatal(err)
		}
		got := string(feed.Data)
		if !strings.Contains(got, "Isi laporan") || strings.Contains(got, "<p>") || strings.Contains(got, "author") {
			t.Fatalf("not cleaned: %s", got)
		}
	}
	if api.calls[pathPress+"status-merapi"] != 1 {
		t.Fatalf("calls = %v", api.calls)
	}
}
