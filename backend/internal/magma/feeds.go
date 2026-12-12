package magma

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
)

const (
	keyFeed          = "feed:"
	keyFeedAttempt   = "feed_attempt"
	keyHazardAt      = "hazard_at:"
	keyHazardAttempt = "hazard_at_attempt"
	keyPress         = "press:"
	keyPressAttempt  = "press_attempt"

	feedMaxPages = 30

	pressFresh = 24 * time.Hour
	pathPress  = "/api/v2/press-release/"

	FeedEvery     = 30 * time.Minute
	feedFresh     = time.Hour
	hazardFresh   = time.Hour
	hazardRetain  = 24 * time.Hour
	hazardSpacing = 3 * time.Second

	pathMyLocation = "/api/public/geohazard/my-location"
)

var feedPaths = []struct{ name, path string }{
	{"vona", "/api/v2/volcano/vona"},
	{"reports", "/api/v2/volcano/var"},
	{"press-releases", "/api/v2/press-release"},
	{"cctv", "/api/v2/volcano/visual"},
	{"seismograms", "/api/v2/volcano/helicorder"},
	{"highlights", "/api/v2/geohazard-dashboard/rektek"},
	{"statistics", "/api/v2/geohazard-dashboard/statistics"},
	{"volcano-summary", "/api/v2/geohazard-dashboard/gunung-api"},
	{"esdm", "/api/v2/home/esdm"},
}

var pagedFeeds = map[string]bool{"press-releases": true, "cctv": true, "seismograms": true}

var ErrUnknownFeed = errors.New("magma: unknown feed")

type Feed struct {
	Source    string          `json:"source"`
	FetchedAt time.Time       `json:"fetched_at"`
	Stale     bool            `json:"stale"`
	Data      json.RawMessage `json:"data"`
}

func FeedNames() []string {
	names := make([]string, 0, len(feedPaths))
	for _, f := range feedPaths {
		names = append(names, f.name)
	}
	return names
}

func (a *Aggregator) RefreshFeeds(ctx context.Context) error {
	allowed, err := a.Cache.reserve(ctx, keyFeedAttempt, FeedEvery-pollSlack)
	if err != nil || !allowed {
		return err
	}
	for _, f := range feedPaths {
		doc, err := a.fetchFeed(ctx, f.name, f.path)
		if err == nil {
			_, err = a.storeDoc(ctx, keyFeed+f.name, doc, feedFresh, MapRetain)
		}
		if err != nil {
			a.Log.Warn("magma feed fetch failed", "source", f.name, "err", err)
		}
	}
	a.prefetchPress(ctx)
	return nil
}

func (a *Aggregator) prefetchPress(ctx context.Context) {
	list, err := a.Feed(ctx, "press-releases")
	if err != nil {
		return
	}
	var known []struct {
		Route string `json:"route"`
	}
	if json.Unmarshal(list.Data, &known) != nil {
		return
	}
	for _, p := range known {
		if p.Route == "" {
			continue
		}
		cached, err := a.Cache.Get(ctx, keyPress+p.Route)
		if err != nil || cached != nil {
			continue
		}
		doc, err := a.API.Get(ctx, pathPress+url.PathEscape(p.Route), nil)
		if err == nil {
			_, err = a.storeDoc(ctx, keyPress+p.Route, doc, pressFresh, MapRetain)
		}
		if err != nil {
			a.Log.Warn("magma press prefetch failed", "route", p.Route, "err", err)
		}
	}
}

func (a *Aggregator) fetchFeed(ctx context.Context, name, path string) (any, error) {
	doc, err := a.API.Get(ctx, path, nil)
	if err != nil || !pagedFeeds[name] {
		return doc, err
	}
	first, ok := unwrap(doc).([]any)
	if !ok {
		return doc, nil
	}
	old, err := a.Cache.Get(ctx, keyFeed+name)
	if err != nil {
		return nil, err
	}
	var saved []any
	if old != nil && json.Unmarshal(old.Value, &saved) != nil {
		saved = nil
	}

	seen := map[string]bool{}
	var all []any
	add := func(rows []any) int {
		added := 0
		for _, row := range rows {
			m, _ := row.(map[string]any)
			if id, ok := m["id"]; ok {
				key := fmt.Sprint(id)
				if seen[key] {
					continue
				}
				seen[key] = true
			}
			all = append(all, row)
			added++
		}
		return added
	}
	total := listTotal(doc)
	if total <= 0 {
		return doc, nil
	}
	add(first)
	if name == "press-releases" && len(saved) >= total {
		add(saved)
		return all[:min(len(all), total)], nil
	}
	for page := 1; page <= feedMaxPages && len(all) < total; page++ {
		next, err := a.API.Get(ctx, path, url.Values{"page": {strconv.Itoa(page)}})
		if err != nil {
			if len(saved) > len(all) {
				return nil, err
			}
			a.Log.Warn("magma feed page failed", "source", name, "page", page, "err", err)
			break
		}
		rows, _ := unwrap(next).([]any)
		if len(rows) == 0 || (add(rows) == 0 && page > 1) {
			break
		}
	}
	return all, nil
}

func listTotal(doc any) int {
	for range 4 {
		m, ok := doc.(map[string]any)
		if !ok {
			break
		}
		for _, holder := range []any{m, m["meta"]} {
			h, _ := holder.(map[string]any)
			if t, ok := h["total"]; ok {
				n, _ := strconv.Atoi(fmt.Sprint(t))
				return n
			}
		}
		doc = m["data"]
	}
	return 0
}

func (a *Aggregator) Feed(ctx context.Context, name string) (*Feed, error) {
	for _, f := range feedPaths {
		if f.name != name {
			continue
		}
		e, err := a.Cache.Get(ctx, keyFeed+name)
		if err != nil {
			return nil, err
		}
		if e == nil {
			return nil, ErrNoData
		}
		return a.feedFrom(e), nil
	}
	return nil, ErrUnknownFeed
}

func (a *Aggregator) HazardAt(ctx context.Context, lat, lng float64) (*Feed, error) {
	la := strconv.FormatFloat(lat, 'f', 3, 64)
	lo := strconv.FormatFloat(lng, 'f', 3, 64)
	key := keyHazardAt + la + "," + lo
	cached, err := a.Cache.Get(ctx, key)
	if err != nil {
		return nil, err
	}
	if cached != nil && cached.Fresh(a.Now()) {
		return a.feedFrom(cached), nil
	}
	fallback := func(cause error) (*Feed, error) {
		if cached != nil {
			return a.feedFrom(cached), nil
		}
		return nil, cause
	}
	allowed, err := a.Cache.reserve(ctx, keyHazardAttempt, hazardSpacing)
	if err != nil {
		return nil, err
	}
	if !allowed {
		return fallback(ErrNoData)
	}
	doc, err := a.API.Get(ctx, pathMyLocation, url.Values{"lat": {la}, "lng": {lo}})
	if err != nil {
		return fallback(err)
	}
	e, err := a.storeDoc(ctx, key, doc, hazardFresh, hazardRetain)
	if err != nil {
		return fallback(err)
	}
	return a.feedFrom(e), nil
}

func (a *Aggregator) Press(ctx context.Context, route string) (*Feed, error) {
	list, err := a.Feed(ctx, "press-releases")
	if err != nil {
		return nil, err
	}
	var known []struct {
		Route string `json:"route"`
	}
	if json.Unmarshal(list.Data, &known) != nil || route == "" || !slices.ContainsFunc(known, func(p struct {
		Route string `json:"route"`
	}) bool {
		return p.Route == route
	}) {
		return nil, ErrUnknownFeed
	}
	cached, err := a.Cache.Get(ctx, keyPress+route)
	if err != nil {
		return nil, err
	}
	if cached != nil && cached.Fresh(a.Now()) {
		return a.feedFrom(cached), nil
	}
	fallback := func(cause error) (*Feed, error) {
		if cached != nil {
			return a.feedFrom(cached), nil
		}
		return nil, cause
	}
	allowed, err := a.Cache.reserve(ctx, keyPressAttempt, hazardSpacing)
	if err != nil {
		return nil, err
	}
	if !allowed {
		return fallback(ErrNoData)
	}
	doc, err := a.API.Get(ctx, pathPress+url.PathEscape(route), nil)
	if err != nil {
		return fallback(err)
	}
	e, err := a.storeDoc(ctx, keyPress+route, doc, pressFresh, MapRetain)
	if err != nil {
		return fallback(err)
	}
	return a.feedFrom(e), nil
}

func (a *Aggregator) feedFrom(e *Entry) *Feed {
	return &Feed{Source: Source, FetchedAt: e.UpdatedAt.UTC(), Stale: !e.Fresh(a.Now()), Data: e.Value}
}

func (a *Aggregator) storeDoc(ctx context.Context, key string, doc any, fresh, retain time.Duration) (*Entry, error) {
	data := unwrap(doc)
	switch data.(type) {
	case map[string]any, []any:
	default:
		return nil, fmt.Errorf("magma %s: unexpected response", key)
	}
	b, err := json.Marshal(clean(data))
	if err != nil {
		return nil, err
	}
	now := a.Now()
	if err := a.Cache.Put(ctx, key, b, now.Add(fresh), now.Add(retain)); err != nil {
		return nil, err
	}
	return &Entry{Value: b, UpdatedAt: now, FreshUntil: now.Add(fresh), ExpiresAt: now.Add(retain)}, nil
}

func clean(v any) any {
	switch x := v.(type) {
	case map[string]any:
		out := make(map[string]any, len(x))
		for k, child := range x {
			if k == "token" || k == "author" {
				continue
			}
			out[k] = clean(child)
		}
		return out
	case []any:
		out := make([]any, len(x))
		for i, child := range x {
			out[i] = clean(child)
		}
		return out
	case string:
		if strings.Contains(x, "<") {
			return plainText(x)
		}
		return x
	}
	return v
}
