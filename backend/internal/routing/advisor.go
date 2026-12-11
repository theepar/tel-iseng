package routing

import (
	"context"
	"errors"
	"fmt"
	"math"
	"slices"
	"sort"
	"strings"
	"sync"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	NearPoskos   = 5
	NearOthers   = 4
	MaxLimit     = 5
	DefaultLimit = 3

	hazardPenaltyMin   = 120.0
	assemblyPenaltyMin = 3.0
	poskoBonusMin      = 15.0
	maxHeightBonusMin  = 15.0
	maxHeightMalusMin  = 10.0

	Disclaimer = "Saran ini dihitung dari zona bahaya resmi dan penutupan jalan yang dilaporkan warga. Ini bukan status gunung api dan bukan pengganti arahan petugas."
)

var (
	ErrRegionNotFound = errors.New("region_not_found")
	ErrOutOfRegion    = errors.New("out_of_region")
	ErrBadMode        = errors.New("bad_mode")
	ErrBusy           = errors.New("routing_busy")
)

var modes = map[string]string{"auto": "berkendara", "motorcycle": "bermotor", "pedestrian": "jalan kaki"}

func ValidMode(m string) bool {
	_, ok := modes[m]
	return ok
}

type Advisor struct {
	sites    *community.Store
	closures *closures.Store
	client   *Client
	slots    chan struct{}
}

func NewAdvisor(sites *community.Store, cl *closures.Store, client *Client) *Advisor {
	return &Advisor{sites: sites, closures: cl, client: client, slots: make(chan struct{}, 4)}
}

type Place struct {
	Lat        float64  `json:"lat"`
	Lng        float64  `json:"lng"`
	ElevationM *float64 `json:"elevation_m,omitempty"`
}

type Destination struct {
	ID         string   `json:"id"`
	Name       string   `json:"name"`
	Type       string   `json:"type"`
	Address    string   `json:"address"`
	Lat        float64  `json:"lat"`
	Lng        float64  `json:"lng"`
	Capacity   int      `json:"capacity"`
	Needs      string   `json:"needs,omitempty"`
	ElevationM *float64 `json:"elevation_m,omitempty"`
	ForumID    string   `json:"forum_id,omitempty"`
}

type Geometry struct {
	Type        string       `json:"type"`
	Coordinates [][2]float64 `json:"coordinates"`
}

type Option struct {
	Rank          int         `json:"rank"`
	Destination   Destination `json:"destination"`
	DistanceM     int         `json:"distance_m"`
	DurationS     int         `json:"duration_s"`
	AvoidsHazards bool        `json:"avoids_hazards"`
	Score         float64     `json:"score"`
	Reasons       []string    `json:"reasons"`
	Warnings      []string    `json:"warnings"`
	Geometry      Geometry    `json:"geometry"`
}

type Avoided struct {
	HazardZones int `json:"hazard_zones"`
	Closures    int `json:"closures"`
}

type Advice struct {
	Region       string   `json:"region"`
	Mode         string   `json:"mode"`
	Origin       Place    `json:"origin"`
	Options      []Option `json:"options"`
	SuggestPosko *Option  `json:"suggest_posko,omitempty"`
	Avoided      Avoided  `json:"avoided"`
	Warnings     []string `json:"warnings"`
	Disclaimer   string   `json:"disclaimer"`
}

type candidate struct {
	shelter region.Shelter
	crow    float64
	cell    Cell
	avoids  bool
	height  *float64
	score   float64
}

func (a *Advisor) Advise(ctx context.Context, slug string, origin Point, mode string, limit int) (*Advice, error) {
	if !ValidMode(mode) {
		return nil, ErrBadMode
	}
	limit = min(max(limit, 1), MaxLimit)
	pack, err := a.sites.Pack(ctx, slug, "")
	if errors.Is(err, community.ErrNotFound) {
		return nil, ErrRegionNotFound
	}
	if err != nil {
		return nil, err
	}
	if pack.Region == nil || !geo.InBBox(pack.Region.BBox, origin.Lat, origin.Lng) {
		return nil, ErrOutOfRegion
	}

	select {
	case a.slots <- struct{}{}:
		defer func() { <-a.slots }()
	default:
		return nil, ErrBusy
	}

	hazards := hazard.Rings(pack.HazardZones, hazard.RouteKinds)
	var blocked []Ring
	if a.closures != nil {
		d, err := a.closures.Changes(ctx, slug, 0)
		if err != nil {
			return nil, err
		}
		if d != nil {
			for _, c := range d.Items {
				if c.State == "active" {
					blocked = append(blocked, hazard.ClosureRing(c.Lat, c.Lng))
				}
			}
		}
	}
	exclude := slices.Concat(hazards, blocked)

	advice := &Advice{
		Region: slug, Mode: mode, Origin: Place{Lat: origin.Lat, Lng: origin.Lng},
		Options: []Option{}, Warnings: []string{}, Disclaimer: Disclaimer,
		Avoided: Avoided{HazardZones: len(hazards), Closures: len(blocked)},
	}
	if hazard.InAny(hazards, origin.Lat, origin.Lng) {
		advice.Warnings = append(advice.Warnings, "Posisimu berada di dalam zona bahaya. Segera menjauh dan ikuti arahan petugas.")
	}

	cands := nearestCandidates(pack.Shelters, hazards, origin)
	var reachable []*candidate
	if len(cands) > 0 {
		targets := make([]Point, len(cands))
		for i, c := range cands {
			targets[i] = Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng}
		}
		cells, avoids, err := a.reach(ctx, mode, origin, targets, exclude, limit)
		if err != nil {
			return nil, err
		}
		for i, c := range cands {
			if cells[i].OK {
				c.cell, c.avoids = cells[i], avoids[i]
				reachable = append(reachable, c)
			}
		}
	}

	if len(reachable) > 0 {
		points := []Point{origin}
		for _, c := range reachable {
			points = append(points, Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng})
		}
		if hs, err := a.client.Heights(ctx, points); err == nil {
			advice.Origin.ElevationM = hs[0]
			for i, c := range reachable {
				c.height = hs[i+1]
			}
		}
		for _, c := range reachable {
			c.score = score(c, advice.Origin.ElevationM)
		}
		sort.SliceStable(reachable, func(i, j int) bool { return reachable[i].score < reachable[j].score })
		if len(reachable) > limit {
			reachable = reachable[:limit]
		}
		advice.Options = a.routes(ctx, slug, mode, origin, reachable, exclude, advice.Origin.ElevationM)
	} else if len(cands) == 0 {
		advice.Warnings = append(advice.Warnings, "Tidak ada posko atau titik kumpul aktif yang bisa dituju.")
	} else {
		advice.Warnings = append(advice.Warnings, "Tidak ada rute jalan yang ditemukan ke posko atau titik kumpul terdekat.")
	}

	hasPosko := false
	for _, o := range advice.Options {
		if o.Destination.Type == "posko" {
			hasPosko = true
		}
	}
	if !hasPosko {
		suggestion, err := a.safePoint(ctx, slug, pack.Region.BBox, pack.HazardZones, origin, mode, exclude, advice.Origin.ElevationM)
		if err != nil {
			return nil, err
		}
		if suggestion != nil {
			advice.SuggestPosko = suggestion
			if len(advice.Options) == 0 {
				first := *suggestion
				first.Rank = 1
				advice.Options = []Option{first}
			}
			advice.Warnings = append(advice.Warnings, "Belum ada posko yang bisa dituju dari posisimu. Titik aman terdekat disarankan sebagai lokasi posko baru.")
		}
	}
	for i := range advice.Options {
		advice.Options[i].Rank = i + 1
	}
	if len(advice.Options) == 0 && len(advice.Warnings) == 0 {
		advice.Warnings = append(advice.Warnings, "Rute ditemukan tetapi gagal diambil. Coba lagi sebentar.")
	}
	return advice, nil
}

func nearestCandidates(shelters []region.Shelter, hazards []Ring, origin Point) []*candidate {
	var poskos, others []*candidate
	for _, s := range shelters {
		if !s.Active || (s.Type != "posko" && s.Type != "shelter" && s.Type != "assembly_point") {
			continue
		}
		if hazard.InAny(hazards, s.Lat, s.Lng) {
			continue
		}
		c := &candidate{shelter: s, crow: geo.Haversine(origin.Lat, origin.Lng, s.Lat, s.Lng)}
		if s.Type == "posko" {
			poskos = append(poskos, c)
		} else {
			others = append(others, c)
		}
	}
	byCrow := func(list []*candidate, n int) []*candidate {
		sort.SliceStable(list, func(i, j int) bool { return list[i].crow < list[j].crow })
		if len(list) > n {
			list = list[:n]
		}
		return list
	}
	return append(byCrow(poskos, NearPoskos), byCrow(others, NearOthers)...)
}

func (a *Advisor) reach(ctx context.Context, mode string, origin Point, targets []Point, exclude []Ring, need int) ([]Cell, []bool, error) {
	out := make([]Cell, len(targets))
	avoids := make([]bool, len(targets))
	reached := 0
	if len(exclude) > 0 {
		cells, err := a.client.Matrix(ctx, mode, origin, targets, exclude)
		if err != nil && !errors.Is(err, ErrNoRoute) {
			return nil, nil, err
		}
		if err == nil {
			for i := range targets {
				if cells[i].OK {
					out[i], avoids[i] = cells[i], true
					reached++
				}
			}
		}
	}
	if len(exclude) == 0 || reached < need {
		cells, err := a.client.Matrix(ctx, mode, origin, targets, nil)
		if err != nil && !errors.Is(err, ErrNoRoute) {
			return nil, nil, err
		}
		if err == nil {
			for i := range targets {
				if !avoids[i] && cells[i].OK {
					out[i] = cells[i]
					avoids[i] = len(exclude) == 0
				}
			}
		}
	}
	return out, avoids, nil
}

func (a *Advisor) routes(ctx context.Context, slug, mode string, origin Point, picked []*candidate, exclude []Ring, originHeight *float64) []Option {
	options := make([]*Option, len(picked))
	var wg sync.WaitGroup
	for i, c := range picked {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var ex []Ring
			if c.avoids {
				ex = exclude
			}
			leg, err := a.client.Route(ctx, mode, origin, Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng}, ex)
			if err != nil {
				return
			}
			options[i] = buildOption(slug, c, leg, mode, originHeight, len(exclude) > 0)
		}()
	}
	wg.Wait()
	out := []Option{}
	for _, o := range options {
		if o != nil {
			out = append(out, *o)
		}
	}
	return out
}

func heightGain(origin, dest *float64) (float64, bool) {
	if origin == nil || dest == nil {
		return 0, false
	}
	return *dest - *origin, true
}

func score(c *candidate, origin *float64) float64 {
	s := c.cell.DurationS / 60
	if !c.avoids {
		s += hazardPenaltyMin
	}
	switch c.shelter.Type {
	case "assembly_point":
		s += assemblyPenaltyMin
	case "posko":
		s -= poskoBonusMin
	}
	if gain, ok := heightGain(origin, c.height); ok {
		s -= math.Max(-maxHeightMalusMin, math.Min(maxHeightBonusMin, gain/10))
	}
	return s
}

func buildOption(slug string, c *candidate, leg *Leg, mode string, origin *float64, hadExclusions bool) *Option {
	s := c.shelter
	dest := Destination{
		ID: s.ID, Name: s.Name, Type: s.Type, Address: s.Address, Lat: s.Lat, Lng: s.Lng,
		Capacity: s.Capacity, Needs: s.Needs, ElevationM: round1(c.height),
	}
	if s.Type == "posko" {
		dest.ForumID = forum.ForumID(slug, s.ID)
	}
	minutes := int(math.Ceil(float64(leg.DurationS) / 60))
	reasons := []string{fmt.Sprintf("%d menit %s, %.1f km.", max(minutes, 1), modes[mode], float64(leg.DistanceM)/1000)}
	warnings := []string{}
	switch {
	case c.avoids && hadExclusions:
		reasons = append(reasons, "Menghindari zona bahaya dan jalan tertutup yang dilaporkan.")
	case !c.avoids:
		warnings = append(warnings, "Tidak ada rute yang menghindari zona bahaya atau jalan tertutup. Rute ini melewatinya, ikuti arahan petugas.")
	}
	if c.height != nil {
		if gain, ok := heightGain(origin, c.height); ok && gain >= 10 {
			reasons = append(reasons, fmt.Sprintf("Ketinggian %d m, %d m lebih tinggi dari posisimu.", int(math.Round(*c.height)), int(math.Round(gain))))
		} else {
			reasons = append(reasons, fmt.Sprintf("Ketinggian %d m.", int(math.Round(*c.height))))
		}
	}
	if s.Capacity > 0 {
		reasons = append(reasons, fmt.Sprintf("Kapasitas %d orang.", s.Capacity))
	}
	if n := strings.TrimSpace(s.Needs); n != "" {
		reasons = append(reasons, "Kebutuhan posko: "+n+".")
	}
	return &Option{
		Destination: dest, DistanceM: leg.DistanceM, DurationS: leg.DurationS, AvoidsHazards: c.avoids,
		Score: math.Round(c.score*10) / 10, Reasons: reasons, Warnings: warnings,
		Geometry: Geometry{Type: "LineString", Coordinates: leg.Coordinates},
	}
}

func round1(v *float64) *float64 {
	if v == nil {
		return nil
	}
	r := math.Round(*v*10) / 10
	return &r
}
