package magma

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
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
