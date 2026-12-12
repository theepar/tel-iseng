package magma

import (
	"context"
	"encoding/json"
	"net/url"
	"slices"
	"strconv"
	"time"
)

const (
	keyVolcanoAll = "map:volcanoes"
	keyMapAttempt = "map_attempt"
	keyMapEvents  = "map:events:"

	MapRetain    = 90 * 24 * time.Hour
	MapEvery     = 10 * time.Minute
	mapStale     = time.Hour
	pagesPerRun  = 5
	maxMapEvents = 1000

	pathMovementList = "/api/v2/ground-movement"
	pathQuakeList    = "/api/v2/earthquake-tsunami"
	pathVenList      = "/api/v2/volcano/ven"
)

func validPoint(lat, lng *float64) bool {
	return lat != nil && lng != nil && *lat >= -13 && *lat <= 9 && *lng >= 92 && *lng <= 143
}

func inArea(events []Event) []Event {
	return slices.DeleteFunc(events, func(e Event) bool { return !validPoint(e.Lat, e.Lng) })
}

type Event struct {
	ID       string   `json:"id"`
	Datetime string   `json:"datetime"`
	Title    string   `json:"title,omitempty"`
	Lat      *float64 `json:"lat"`
	Lng      *float64 `json:"lng"`
	Tsunami  bool     `json:"tsunami,omitempty"`
}

type MapData struct {
	Source          string         `json:"source"`
	FetchedAt       time.Time      `json:"fetched_at"`
	Stale           bool           `json:"stale"`
	Volcanoes       []VolcanoLevel `json:"volcanoes"`
	GroundMovements []Event        `json:"ground_movements"`
	Earthquakes     []Event        `json:"earthquakes"`
	Eruptions       []Event        `json:"eruptions"`
}

type eventLog struct {
	Events []Event `json:"events"`
	Next   int     `json:"next"`
}

type eventKind struct {
	name     string
	path     string
	maxPages int
	title    func(map[string]any) string
}

var eventKinds = []eventKind{
	{"movement", pathMovementList, 100, func(m map[string]any) string { return str(m, keysRegency) }},
	{"earthquake", pathQuakeList, 100, quakeTitle},
	{"eruption", pathVenList, 10, func(m map[string]any) string { return str(m, keysName) }},
}

func quakeTitle(m map[string]any) string {
	title := str(m, []string{"lokasi", "kota_terdekat", "judul"})
	if mag := str(m, keysMagnitude); mag != "" {
		return "M" + mag + " " + title
	}
	return title
}

func (a *Aggregator) storeVolcanoes(ctx context.Context, levels []VolcanoLevel) {
	b, _ := json.Marshal(levels)
	now := a.Now()
	if err := a.Cache.Put(ctx, keyVolcanoAll, b, now.Add(mapStale), now.Add(MapRetain)); err != nil {
		a.Log.Warn("magma volcano cache", "err", err)
	}
}

func (a *Aggregator) saveRadii(ctx context.Context, levels []VolcanoLevel) {
	e, err := a.Cache.Get(ctx, keyVolcanoAll)
	var all []VolcanoLevel
	if err != nil || e == nil || json.Unmarshal(e.Value, &all) != nil {
		return
	}
	radius := map[string]*float64{}
	for _, v := range levels {
		radius[v.Code] = v.DangerRadiusKm
	}
	for i := range all {
		all[i].DangerRadiusKm = radius[all[i].Code]
	}
	a.storeVolcanoes(ctx, all)
}

func (a *Aggregator) readEvents(ctx context.Context, name string) (eventLog, *Entry) {
	var log eventLog
	e, err := a.Cache.Get(ctx, keyMapEvents+name)
	if err != nil || e == nil || json.Unmarshal(e.Value, &log) != nil {
		return eventLog{}, nil
	}
	return log, e
}

func (a *Aggregator) RefreshMap(ctx context.Context) error {
	allowed, err := a.Cache.reserve(ctx, keyMapAttempt, MapEvery-pollSlack)
	if err != nil || !allowed {
		return err
	}
	for _, kind := range eventKinds {
		if err := a.refreshEvents(ctx, kind); err != nil {
			a.Log.Warn("magma map fetch failed", "source", kind.name, "err", err)
		}
	}
	return nil
}

func (a *Aggregator) refreshEvents(ctx context.Context, kind eventKind) error {
	log, _ := a.readEvents(ctx, kind.name)
	if log.Next == 0 {
		log.Next = 2
	}
	pages := []int{1}
	for p := log.Next; p < log.Next+pagesPerRun-1 && p <= kind.maxPages; p++ {
		pages = append(pages, p)
	}
	seen := map[string]Event{}
	for _, ev := range log.Events {
		seen[ev.ID] = ev
	}
	var failed error
	for _, page := range pages {
		doc, err := a.API.Get(ctx, kind.path, url.Values{"page": {strconv.Itoa(page)}})
		if err != nil {
			failed = err
			break
		}
		rows := asList(doc)
		for _, m := range rows {
			ev := Event{ID: str(m, keysID), Datetime: str(m, keysDatetime), Title: kind.title(m), Lat: num(m, keysLat), Lng: num(m, keysLng)}
			flag, _ := lookup(m, keysTsunami)
			ev.Tsunami = parseBool(flag)
			if ev.ID != "" && ev.Lat != nil && ev.Lng != nil {
				seen[ev.ID] = ev
			}
		}
		if page == 1 {
			continue
		}
		log.Next = page + 1
		if len(rows) == 0 {
			log.Next = kind.maxPages + 1
			break
		}
	}
	if len(seen) == 0 {
		return failed
	}
	log.Events = make([]Event, 0, len(seen))
	for _, ev := range seen {
		log.Events = append(log.Events, ev)
	}
	slices.SortFunc(log.Events, func(x, y Event) int {
		switch {
		case x.Datetime > y.Datetime:
			return -1
		case x.Datetime < y.Datetime:
			return 1
		case x.ID < y.ID:
			return -1
		case x.ID > y.ID:
			return 1
		}
		return 0
	})
	if len(log.Events) > maxMapEvents {
		log.Events = log.Events[:maxMapEvents]
	}
	b, _ := json.Marshal(log)
	now := a.Now()
	if err := a.Cache.Put(ctx, keyMapEvents+kind.name, b, now.Add(mapStale), now.Add(MapRetain)); err != nil {
		return err
	}
	return failed
}

func (a *Aggregator) Map(ctx context.Context) (*MapData, error) {
	data := &MapData{Source: Source, Volcanoes: []VolcanoLevel{}, GroundMovements: []Event{}, Earthquakes: []Event{}, Eruptions: []Event{}}
	var newest *Entry
	keep := func(e *Entry) {
		if e != nil && (newest == nil || e.UpdatedAt.After(newest.UpdatedAt)) {
			newest = e
		}
	}
	if e, err := a.Cache.Get(ctx, keyVolcanoAll); err != nil {
		return nil, err
	} else if e != nil && json.Unmarshal(e.Value, &data.Volcanoes) == nil {
		keep(e)
	}
	for name, dst := range map[string]*[]Event{"movement": &data.GroundMovements, "earthquake": &data.Earthquakes, "eruption": &data.Eruptions} {
		log, e := a.readEvents(ctx, name)
		if len(log.Events) > 0 {
			*dst = inArea(log.Events)
			keep(e)
		}
	}
	if newest == nil {
		return nil, ErrNoData
	}
	data.FetchedAt = newest.UpdatedAt.UTC()
	data.Stale = !newest.Fresh(a.Now())
	return data, nil
}
