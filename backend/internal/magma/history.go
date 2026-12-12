package magma

import (
	"context"
	"regexp"
	"slices"
	"strings"
	"time"
)

const (
	eruptionHistory = 90 * 24 * time.Hour
	detailRunes     = 1500
)

var placeRe = regexp.MustCompile(`(?i)\b(?:dusun|desa|kelurahan|kecamatan|kec\.|kabupaten|kab\.|kota|provinsi|prov\.)\s.*`)

var regencyRe = regexp.MustCompile(`(?i)\b(?:kabupaten|kab\.|kota)\s+[^,;]+`)

type Record struct {
	Event
	Kind      string   `json:"kind,omitempty"`
	Location  string   `json:"location,omitempty"`
	Detail    string   `json:"detail,omitempty"`
	Advice    string   `json:"advice,omitempty"`
	Magnitude *float64 `json:"magnitude,omitempty"`
	DepthKm   *float64 `json:"depth_km,omitempty"`
	Level     int      `json:"level,omitempty"`
}

type History struct {
	Source        string    `json:"source"`
	FetchedAt     time.Time `json:"fetched_at"`
	Stale         bool      `json:"stale"`
	EruptionsDays int       `json:"eruptions_days"`
	Events        []Record  `json:"events"`
}

var zoneHours = map[string]int{"WIB": 7, "WITA": 8, "WIT": 9}

func eventTime(raw, zone string) string {
	if _, err := time.Parse(time.RFC3339, raw); err == nil {
		return raw
	}
	hours, ok := zoneHours[strings.ToUpper(strings.TrimSpace(zone))]
	if !ok {
		hours, zone = 7, "WIB"
	}
	at, err := time.ParseInLocation(time.DateTime, raw, time.FixedZone(zone, hours*3600))
	if err != nil {
		return raw
	}
	return at.Format(time.RFC3339)
}

func parseEventTime(raw string) time.Time {
	for _, layout := range []string{time.RFC3339, time.DateTime, time.DateOnly} {
		if at, err := time.Parse(layout, raw); err == nil {
			return at
		}
	}
	return time.Time{}
}

func shorten(s string) string {
	r := []rune(s)
	if len(r) <= detailRunes {
		return s
	}
	return strings.TrimSpace(string(r[:detailRunes])) + "…"
}

func joinText(sep string, parts ...string) string {
	return strings.Join(slices.DeleteFunc(parts, func(p string) bool { return p == "" }), sep)
}

func advice(m map[string]any) string {
	return shorten(plainText(recommendations(m)))
}

func eruptionDetail(m map[string]any, r *Record) {
	d := obj(m, []string{"deskripsi"})
	r.Detail = shorten(joinText("\n", plainText(str(d, []string{"visual"})), plainText(str(d, []string{"instrumental"}))))
	if lv, ok := lookup(m, []string{"tingkat_aktivitas"}); ok {
		r.Level = parseLevel(lv)
	}
	r.Advice = advice(m)
}

func quakeDetail(m map[string]any, r *Record) {
	r.Location = str(m, []string{"kota_terdekat", "lokasi"})
	r.Magnitude = num(m, keysMagnitude)
	r.DepthKm = num(m, keysDepth)
	r.Detail = shorten(plainText(str(m, []string{"deskripsi"})))
	r.Advice = advice(m)
}

func movementDetail(m map[string]any, r *Record) {
	r.Location = joinText(", ",
		str(m, []string{"kelurahan"}), str(m, []string{"kecamatan"}), str(m, keysRegency), str(m, []string{"provinsi"}))
	heading := strings.Join(strings.Fields(plainText(str(m, []string{"judul"}))), " ")
	if r.Location == "" {
		r.Location = placeRe.FindString(heading)
	}
	if r.Title == "" {
		r.Title = regencyRe.FindString(r.Location)
	}
	if r.Title == "" {
		r.Title = heading
	}
	r.Detail = shorten(joinText("\n", heading, plainText(str(m, []string{"deskripsi"}))))
	r.Advice = advice(m)
}

func (a *Aggregator) History(ctx context.Context) (*History, error) {
	out := &History{Source: Source, EruptionsDays: int(eruptionHistory / (24 * time.Hour)), Events: []Record{}}
	var newest *Entry
	regions := map[string]string{}
	for _, v := range a.volcanoes(ctx) {
		regions[v.Name] = v.Region
	}
	for _, kind := range eventKinds {
		log, e := a.readEvents(ctx, kind.name)
		for _, r := range log.Events {
			r.Kind = kind.name
			if r.Kind == "eruption" && r.Location == "" {
				r.Location = regions[r.Title]
			}
			out.Events = append(out.Events, r)
		}
		if e != nil && (newest == nil || e.UpdatedAt.After(newest.UpdatedAt)) {
			newest = e
		}
	}
	if newest == nil {
		return nil, ErrNoData
	}
	slices.SortStableFunc(out.Events, func(x, y Record) int {
		return parseEventTime(y.Datetime).Compare(parseEventTime(x.Datetime))
	})
	out.FetchedAt = newest.UpdatedAt.UTC()
	out.Stale = !newest.Fresh(a.Now())
	return out, nil
}
