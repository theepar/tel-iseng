package magma

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/url"
	"slices"
	"sync"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/geo"
)

const (
	Source = "PVMBG / MAGMA Indonesia"

	keyStatus        = "status"
	keyStatusAttempt = "status_attempt"
	keyVarPref       = "var:"
	keyVarAttempt    = "var_attempt:"
	StatusFresh      = 3 * time.Minute
	VarFresh         = 10 * time.Minute
	pollSlack        = 5 * time.Second

	Retain = MapRetain

	maxVarCalls = 12

	pathVolcanoList    = "/api/v2/volcano/list"
	pathVar            = "/api/v2/volcano/var/"
	pathVenLatest      = "/api/v2/volcano/ven/latest"
	pathQuakeLatest    = "/api/v2/earthquake-tsunami/latest"
	pathMovementLatest = "/api/v2/ground-movement/latest"
)

type Fetcher interface {
	Get(ctx context.Context, path string, query url.Values) (any, error)
}

type Aggregator struct {
	API   Fetcher
	Cache *Cache
	Log   *slog.Logger
	Now   func() time.Time

	RegionCodes []string
	PollEvery   time.Duration

	mu    sync.Mutex
	varMu sync.Mutex
}

var ErrNoData = errors.New("magma: no data available")

func (a *Aggregator) Status(ctx context.Context) (*Status, error) {
	if st, fresh := a.cachedStatus(ctx); st != nil {
		st.Stale = !fresh
		return st, nil
	}
	return nil, ErrNoData
}

func (a *Aggregator) cachedStatus(ctx context.Context) (*Status, bool) {
	st, entry := a.readStatus(ctx)
	return st, entry != nil && entry.Fresh(a.Now())
}

func (a *Aggregator) readStatus(ctx context.Context) (*Status, *Entry) {
	e, err := a.Cache.Get(ctx, keyStatus)
	if err != nil || e == nil {
		return nil, nil
	}
	var st Status
	if json.Unmarshal(e.Value, &st) != nil {
		return nil, nil
	}
	return &st, e
}

func (a *Aggregator) refresh(ctx context.Context) (*Status, error) {
	a.mu.Lock()
	defer a.mu.Unlock()

	prev, prevEntry := a.readStatus(ctx)
	interval := max(a.PollEvery, time.Minute)
	if a.PollEvery == 0 {
		interval = StatusFresh
	}
	allowed, err := a.Cache.reserve(ctx, keyStatusAttempt, interval-pollSlack)
	if err != nil || !allowed {
		return nil, err
	}

	st := &Status{Source: Source}
	failures := 0
	fail := func(what string, err error) {
		failures++
		st.Partial = true
		a.Log.Warn("magma fetch failed", "source", what, "err", err)
	}

	levels, levelErr := a.volcanoLevels(ctx)
	if levelErr != nil {
		fail("volcano", levelErr)
		if prev != nil {
			st.VolcanoLevels = prev.VolcanoLevels
		}
	} else {
		st.VolcanoLevels = levels
	}

	if doc, err := a.API.Get(ctx, pathVenLatest, nil); err != nil {
		fail("ven", err)
		if prev != nil {
			st.LatestEruption = prev.LatestEruption
		}
	} else {
		st.LatestEruption = mapEruption(first(doc))
	}

	if doc, err := a.API.Get(ctx, pathQuakeLatest, nil); err != nil {
		fail("earthquake", err)
		if prev != nil {
			st.LatestEarthquake = prev.LatestEarthquake
		}
	} else {
		st.LatestEarthquake = mapEarthquake(first(doc))
	}

	if doc, err := a.API.Get(ctx, pathMovementLatest, nil); err != nil {
		fail("ground_movement", err)
		if prev != nil {
			st.LatestGroundMovement = prev.LatestGroundMovement
		}
	} else {
		st.LatestGroundMovement = mapGroundMovement(first(doc))
	}

	if failures == 4 {
		return nil, ErrNoData
	}
	if st.VolcanoLevels == nil {
		st.VolcanoLevels = []VolcanoLevel{}
	}
	if levelErr == nil {
		a.enrichVolcanoLevels(ctx, st.VolcanoLevels)
		a.fillRadii(ctx, st.VolcanoLevels)
		a.saveRadii(ctx, st.VolcanoLevels)
	}

	now := a.Now()
	st.FetchedAt = now.UTC()
	st.ExpiresAt = now.Add(interval).UTC()
	retainUntil := now.Add(Retain)
	if failures > 0 && prevEntry != nil {
		retainUntil = prevEntry.ExpiresAt
	}
	b, _ := json.Marshal(st)
	if err := a.Cache.Put(ctx, keyStatus, b, st.ExpiresAt, retainUntil); err != nil {
		return nil, err
	}
	return st, nil
}

func (a *Aggregator) Previous(ctx context.Context) *Status {
	st, _ := a.cachedStatus(ctx)
	return st
}

func (a *Aggregator) volcanoLevels(ctx context.Context) ([]VolcanoLevel, error) {
	doc, err := a.API.Get(ctx, pathVolcanoList, nil)
	if err != nil {
		return nil, err
	}

	rows, ok := unwrap(doc).([]any)
	if !ok {
		return nil, errors.New("magma volcano list: expected an array")
	}
	levels := make([]VolcanoLevel, 0, len(rows))
	all := make([]VolcanoLevel, 0, len(rows))
	for _, m := range asList(rows) {
		code := str(m, keysCode)
		if code == "" {
			continue
		}
		lv, _ := lookup(m, keysLevel)
		level := parseLevel(lv)

		if level == 0 {
			continue
		}
		since := str(m, keysSince)
		if since == "" {
			since = str(obj(m, []string{"since"}), []string{"date"})
		}
		volcano := VolcanoLevel{
			Code:   code,
			Name:   str(m, keysName),
			Region: joinText(", ", str(m, []string{"ga_kab_gapi"}), str(m, []string{"ga_prov_gapi"})),
			Level:  level,
			Status: LevelNames[level],
			Since:  since,
			Lat:    num(m, keysLat),
			Lng:    num(m, keysLng),
		}
		all = append(all, volcano)
		if level >= 2 || slices.Contains(a.RegionCodes, code) {
			levels = append(levels, volcano)
		}
	}
	if len(all) > 0 {
		a.storeVolcanoes(ctx, all)
	}

	slices.SortFunc(levels, func(x, y VolcanoLevel) int { return y.Level - x.Level })
	return levels, nil
}

func (a *Aggregator) enrichVolcanoLevels(ctx context.Context, levels []VolcanoLevel) {
	calls := 0
	for i := range levels {
		v := &levels[i]
		if v.Level < 3 && !slices.Contains(a.RegionCodes, v.Code) {
			continue
		}
		if calls >= maxVarCalls {
			break
		}
		calls++
		if rep, err := a.Var(ctx, v.Code); err == nil {
			v.Rekomendasi = rep.Rekomendasi
			v.DangerRadiusKm = rep.DangerRadiusKm
		}
	}
}

func (a *Aggregator) Var(ctx context.Context, code string) (*VarReport, error) {
	a.varMu.Lock()
	defer a.varMu.Unlock()

	key := keyVarPref + code
	var cached *VarReport
	if e, err := a.Cache.Get(ctx, key); err != nil {
		return nil, err
	} else if e != nil {
		var rep VarReport
		if json.Unmarshal(e.Value, &rep) == nil {
			rep.setRadius()
			if e.Fresh(a.Now()) {
				return &rep, nil
			}
			cached = &rep
		}
	}

	allowed, err := a.Cache.reserve(ctx, keyVarAttempt+code, VarFresh)
	if err != nil {
		return nil, err
	}
	if !allowed {
		if cached != nil {
			return cached, nil
		}
		return nil, ErrNoData
	}
	doc, err := a.API.Get(ctx, pathVar+url.PathEscape(code), nil)
	if err != nil {
		if cached != nil {
			return cached, nil
		}
		return nil, err
	}
	rep := mapVar(code, unwrap(doc), a.Now())
	if rep == nil {
		if cached != nil {
			return cached, nil
		}
		return nil, fmt.Errorf("magma var %s: unexpected response", code)
	}
	b, _ := json.Marshal(rep)
	now := a.Now()
	if err := a.Cache.Put(ctx, key, b, now.Add(VarFresh), now.Add(MapRetain)); err != nil {
		return nil, err
	}
	return rep, nil
}

func mapVar(code string, doc any, now time.Time) *VarReport {
	m := first(doc)
	if m == nil {
		return nil
	}
	report := obj(m, keysVarReport)
	if report == nil {
		report = m
	}
	rek := plainText(str(report, keysRekomendasi))
	if rek == "" {
		rek = plainText(str(m, keysRekomendasi))
	}
	volcano := obj(m, []string{"gunung_api"})
	if volcano == nil {
		volcano = m
	}
	rep := &VarReport{Code: code, Name: str(volcano, keysName), Rekomendasi: rek, FetchedAt: now.UTC(), Source: Source}
	lv, _ := lookup(report, keysLevel)
	if rep.Level = parseLevel(lv); rep.Level == 0 {
		lv, _ = lookup(volcano, keysLevel)
		rep.Level = parseLevel(lv)
	}
	rep.Status = LevelNames[rep.Level]
	rep.setRadius()
	return rep
}

func (r *VarReport) setRadius() {
	if km, ok := geo.MaxRadiusKm(r.Rekomendasi); ok {
		r.DangerRadiusKm = &km
	}
}

func mapEruption(m map[string]any) *Eruption {
	if m == nil {
		return nil
	}
	return &Eruption{
		ID:          str(m, keysID),
		Code:        str(m, keysCode),
		Datetime:    str(m, keysDatetime),
		Lat:         num(m, keysLat),
		Lng:         num(m, keysLng),
		Rekomendasi: plainText(str(m, keysRekomendasi)),
	}
}

func mapEarthquake(m map[string]any) *Earthquake {
	if m == nil {
		return nil
	}
	tsu, _ := lookup(m, keysTsunami)
	return &Earthquake{
		ID:                str(m, keysID),
		Datetime:          str(m, keysDatetime),
		Magnitude:         num(m, keysMagnitude),
		Kedalaman:         str(m, keysDepth),
		Lat:               num(m, keysLat),
		Lng:               num(m, keysLng),
		BerpotensiTsunami: parseBool(tsu),
		Rekomendasi:       plainText(str(m, keysRekomendasi)),
	}
}

func mapGroundMovement(m map[string]any) *GroundMovement {
	if m == nil {
		return nil
	}
	report := obj(m, []string{"laporan"})
	if report == nil {
		report = m
	}
	movement := &GroundMovement{
		ID:            str(report, keysID),
		Datetime:      str(report, keysDatetime),
		Lat:           num(report, keysLat),
		Lng:           num(report, keysLng),
		KabupatenKota: str(report, keysRegency),
		Rekomendasi:   plainText(recommendations(m)),
	}
	if !validPoint(movement.Lat, movement.Lng) {
		movement.Lat, movement.Lng = nil, nil
	}
	return movement
}
