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

	keyStatus   = "status"
	keyVarPref  = "var:"
	StatusFresh = 3 * time.Minute
	VarFresh    = 10 * time.Minute
	// Retain is how long stale MAGMA data may be served when MAGMA is down.
	// Well under the 7-day NDA limit.
	Retain = 24 * time.Hour

	maxVarCalls = 12

	pathStatusDate     = "/api/v2/volcano/list/status-date"
	pathVolcanoList    = "/api/v2/volcano/list"
	pathVar            = "/api/v2/volcano/var/"
	pathVenLatest      = "/api/v2/volcano/ven/latest"
	pathQuakeLatest    = "/api/v2/earthquake-tsunami/latest"
	pathMovementLatest = "/api/v2/ground-movement/latest"
)

type VolcanoLevel struct {
	Code           string   `json:"code"`
	Name           string   `json:"name"`
	Level          int      `json:"level"`
	Status         string   `json:"status"`
	Since          string   `json:"since,omitempty"`
	Lat            *float64 `json:"lat"`
	Lng            *float64 `json:"lng"`
	DangerRadiusKm *float64 `json:"danger_radius_km"`
	Rekomendasi    string   `json:"rekomendasi,omitempty"`
}

type Eruption struct {
	ID          string   `json:"id"`
	Code        string   `json:"code"`
	Datetime    string   `json:"datetime"`
	Lat         *float64 `json:"lat"`
	Lng         *float64 `json:"lng"`
	Rekomendasi string   `json:"rekomendasi,omitempty"`
}

type Earthquake struct {
	ID                string   `json:"id"`
	Datetime          string   `json:"datetime"`
	Magnitude         *float64 `json:"magnitude"`
	Kedalaman         string   `json:"kedalaman,omitempty"`
	Lat               *float64 `json:"lat"`
	Lng               *float64 `json:"lng"`
	BerpotensiTsunami bool     `json:"berpotensi_tsunami"`
	Rekomendasi       string   `json:"rekomendasi,omitempty"`
}

type GroundMovement struct {
	ID            string   `json:"id"`
	Datetime      string   `json:"datetime"`
	Lat           *float64 `json:"lat"`
	Lng           *float64 `json:"lng"`
	KabupatenKota string   `json:"kabupaten_kota,omitempty"`
	Rekomendasi   string   `json:"rekomendasi,omitempty"`
}

// Status is the aggregated hazard status served at /api/magma/status.
type Status struct {
	FetchedAt            time.Time       `json:"fetched_at"`
	ExpiresAt            time.Time       `json:"expires_at"`
	Source               string          `json:"source"`
	Stale                bool            `json:"stale"`
	Partial              bool            `json:"partial"`
	VolcanoLevels        []VolcanoLevel  `json:"volcano_levels"`
	LatestEruption       *Eruption       `json:"latest_eruption"`
	LatestEarthquake     *Earthquake     `json:"latest_earthquake"`
	LatestGroundMovement *GroundMovement `json:"latest_ground_movement"`
}

// VarReport is a trimmed volcanic activity report for one volcano.
type VarReport struct {
	Code           string    `json:"code"`
	Name           string    `json:"name,omitempty"`
	Level          int       `json:"level,omitempty"`
	Status         string    `json:"status,omitempty"`
	Rekomendasi    string    `json:"rekomendasi"`
	DangerRadiusKm *float64  `json:"danger_radius_km"`
	FetchedAt      time.Time `json:"fetched_at"`
	Source         string    `json:"source"`
}

// Fetcher is the subset of Client used by the aggregator (fakeable in tests).
type Fetcher interface {
	Get(ctx context.Context, path string, query url.Values) (any, error)
}

type Aggregator struct {
	API   Fetcher
	Cache *Cache
	Log   *slog.Logger
	Now   func() time.Time
	// RegionCodes are always included and always get a VAR lookup.
	RegionCodes []string

	mu sync.Mutex // one refresh at a time
}

var ErrNoData = errors.New("magma: no data available")

// Status returns fresh data when cached, refreshes otherwise, and falls back
// to stale data (flagged) when MAGMA is unreachable.
func (a *Aggregator) Status(ctx context.Context) (*Status, error) {
	if st, fresh := a.cachedStatus(ctx); st != nil && fresh {
		return st, nil
	}
	st, err := a.Refresh(ctx)
	if err == nil {
		return st, nil
	}
	if cached, _ := a.cachedStatus(ctx); cached != nil {
		cached.Stale = true
		return cached, nil
	}
	return nil, err
}

func (a *Aggregator) cachedStatus(ctx context.Context) (*Status, bool) {
	e, err := a.Cache.Get(ctx, keyStatus)
	if err != nil || e == nil {
		return nil, false
	}
	var st Status
	if json.Unmarshal(e.Value, &st) != nil {
		return nil, false
	}
	return &st, e.Fresh(a.Now())
}

// Refresh fetches every source. A failed source keeps its previous value and
// marks the status partial; if every source fails, Refresh returns an error.
func (a *Aggregator) Refresh(ctx context.Context) (*Status, error) {
	return a.refresh(ctx, false)
}

// refresh with force=true refetches even when the cached copy is fresh.
func (a *Aggregator) refresh(ctx context.Context, force bool) (*Status, error) {
	a.mu.Lock()
	defer a.mu.Unlock()

	// Another caller may have refreshed while we waited.
	if st, fresh := a.cachedStatus(ctx); !force && st != nil && fresh {
		return st, nil
	}
	prev, _ := a.cachedStatus(ctx)

	now := a.Now()
	st := &Status{FetchedAt: now.UTC(), ExpiresAt: now.Add(StatusFresh).UTC(), Source: Source}
	failures := 0
	fail := func(what string, err error) {
		failures++
		st.Partial = true
		a.Log.Warn("magma fetch failed", "source", what, "err", err)
	}

	if levels, err := a.volcanoLevels(ctx); err != nil {
		fail("volcano", err)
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

	b, _ := json.Marshal(st)
	if err := a.Cache.Put(ctx, keyStatus, b, now.Add(StatusFresh), now.Add(Retain)); err != nil {
		return nil, err
	}
	return st, nil
}

// Previous returns the last stored status without fetching (nil if none).
func (a *Aggregator) Previous(ctx context.Context) *Status {
	st, _ := a.cachedStatus(ctx)
	return st
}

func (a *Aggregator) volcanoLevels(ctx context.Context) ([]VolcanoLevel, error) {
	doc, err := a.API.Get(ctx, pathStatusDate, nil)
	if err != nil {
		return nil, err
	}

	var levels []VolcanoLevel
	for _, m := range asList(doc) {
		code := str(m, keysCode)
		if code == "" {
			continue
		}
		lv, _ := lookup(m, keysLevel)
		level := parseLevel(lv)
		// Normal volcanoes are left out unless they are in a region.
		if level < 2 && !slices.Contains(a.RegionCodes, code) {
			continue
		}
		levels = append(levels, VolcanoLevel{
			Code:   code,
			Name:   str(m, keysName),
			Level:  level,
			Status: LevelNames[level],
			Since:  str(m, keysSince),
			Lat:    num(m, keysLat),
			Lng:    num(m, keysLng),
		})
	}

	// Coordinates come from the volcano list when status-date lacks them.
	if slices.ContainsFunc(levels, func(v VolcanoLevel) bool { return v.Lat == nil }) {
		if list, err := a.API.Get(ctx, pathVolcanoList, nil); err == nil {
			coords := map[string][2]*float64{}
			for _, m := range asList(list) {
				coords[str(m, keysCode)] = [2]*float64{num(m, keysLat), num(m, keysLng)}
			}
			for i := range levels {
				if c, ok := coords[levels[i].Code]; ok && levels[i].Lat == nil {
					levels[i].Lat, levels[i].Lng = c[0], c[1]
				}
			}
		}
	}

	// Danger radius from the latest VAR for region volcanoes and level >= 3.
	slices.SortFunc(levels, func(x, y VolcanoLevel) int { return y.Level - x.Level })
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
	return levels, nil
}

// Var returns the latest VAR for a volcano, cached for VarFresh.
func (a *Aggregator) Var(ctx context.Context, code string) (*VarReport, error) {
	key := keyVarPref + code
	var cached *VarReport
	if e, _ := a.Cache.Get(ctx, key); e != nil {
		var rep VarReport
		if json.Unmarshal(e.Value, &rep) == nil {
			if e.Fresh(a.Now()) {
				return &rep, nil
			}
			cached = &rep
		}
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
		return nil, fmt.Errorf("magma var %s: unexpected response", code)
	}
	b, _ := json.Marshal(rep)
	a.Cache.Put(ctx, key, b, a.Now().Add(VarFresh), a.Now().Add(Retain))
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
	rek := str(report, keysRekomendasi)
	if rek == "" {
		rek = str(m, keysRekomendasi)
	}
	rep := &VarReport{Code: code, Name: str(m, keysName), Rekomendasi: rek, FetchedAt: now.UTC(), Source: Source}
	lv, _ := lookup(report, keysLevel)
	if rep.Level = parseLevel(lv); rep.Level == 0 {
		lv, _ = lookup(m, keysLevel)
		rep.Level = parseLevel(lv)
	}
	rep.Status = LevelNames[rep.Level]
	if km, ok := geo.MaxRadiusKm(rek); ok {
		rep.DangerRadiusKm = &km
	}
	return rep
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
		Rekomendasi: str(m, keysRekomendasi),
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
		Rekomendasi:       str(m, keysRekomendasi),
	}
}

func mapGroundMovement(m map[string]any) *GroundMovement {
	if m == nil {
		return nil
	}
	return &GroundMovement{
		ID:            str(m, keysID),
		Datetime:      str(m, keysDatetime),
		Lat:           num(m, keysLat),
		Lng:           num(m, keysLng),
		KabupatenKota: str(m, keysRegency),
		Rekomendasi:   str(m, keysRekomendasi),
	}
}
