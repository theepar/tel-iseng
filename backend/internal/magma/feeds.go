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
		doc, err := a.API.Get(ctx, f.path, nil)
		if err == nil {
			_, err = a.storeDoc(ctx, keyFeed+f.name, doc, feedFresh, MapRetain)
		}
		if err != nil {
			a.Log.Warn("magma feed fetch failed", "source", f.name, "err", err)
		}
	}
	return nil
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
