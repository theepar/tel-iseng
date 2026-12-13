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
	"github.com/theepar/tel-iseng/backend/internal/dangerzone"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/national"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	NearPoskos   = 5
	NearOthers   = 4
	MaxLimit     = 5
	DefaultLimit = 3

	TargetID = "target"

	zoneReachKm       = 60.0
	closureReachDeg   = 0.5
	pointReachKm      = 30.0
	nationalPoints    = 40
	candidateReachM   = 50000.0
	outsideWarning    = "Di daerah ini hanya radius gunung api dari MAGMA yang dihindari. Peta zona bahaya rinci belum tersedia."
	targetInDanger    = "Tujuan berada di dalam zona bahaya. Ikuti arahan petugas."
	targetDefaultName = "Tujuan"

	hazardPenaltyMin   = 120.0
	assemblyPenaltyMin = 3.0
	maxHeightBonusMin  = 15.0
	maxHeightMalusMin  = 10.0

	MaxPeople = 500
	MaxNeeds  = 6

	CapacityShortfallMaxMin   = 30.0
	MissingCriticalPenaltyMin = 25.0
	MissingNeedPenaltyMin     = 6.0
	HeadingMaxPenaltyMin      = 8.0
	HeadingFreeDiffDeg        = 60.0
	HeadingRampDeg            = 120.0
	HeadingBehindDiffDeg      = 120.0
	HeadingHazardKm           = 3.0
	HeadingHazardConeDeg      = 45.0
	HeadingMinDistanceM       = 30.0

	hazardSampleM  = 100.0
	hazardMaxSteps = 2000

	unverifiedWarning = "Titik ini usulan dari data OpenStreetMap, belum diverifikasi petugas."

	ExitPointID = "exit-point"

	dangerWarning           = "Posisimu berada di dalam zona bahaya. Segera menjauh dan ikuti arahan petugas."
	exitFirstWarning        = "Posisimu berada di dalam zona bahaya dan belum ada posko yang bisa dituju. Keluar dari zona bahaya dulu, cari posko setelah kamu aman."
	noPoskoWarning          = "Belum ada posko yang bisa dituju dari posisimu. Titik aman terdekat disarankan sebagai lokasi posko baru."
	noPoskoAfterExitWarning = "Belum ada posko yang bisa dituju. Setelah kamu aman, titik aman terdekat bisa dijadikan lokasi posko baru."

	Disclaimer = "Saran ini dihitung dari zona bahaya resmi dan penutupan jalan yang dilaporkan warga. Ini bukan status gunung api dan bukan pengganti arahan petugas."
)

var (
	ErrRegionNotFound = errors.New("region_not_found")
	ErrOutOfRegion    = errors.New("out_of_region")
	ErrBadMode        = errors.New("bad_mode")
	ErrBadPeople      = errors.New("bad_people")
	ErrBadNeeds       = errors.New("bad_needs")
	ErrBadHeading     = errors.New("bad_heading")
	ErrBusy           = errors.New("routing_busy")
)

var modes = map[string]string{"auto": "berkendara", "motorcycle": "bermotor", "pedestrian": "jalan kaki"}

var (
	Needs         = []string{"accessible", "water", "toilet", "kitchen", "power", "medical"}
	criticalNeeds = map[string]bool{"accessible": true, "medical": true}
)

func ValidMode(m string) bool {
	_, ok := modes[m]
	return ok
}

type Advisor struct {
	sites    *community.Store
	closures *closures.Store
	client   *Client
	slots    chan struct{}

	Ranker *Ranker
	Zones  dangerzone.Source
	Points *national.Index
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
	Steps         []Step      `json:"steps,omitempty"`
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
	ExitFirst    bool     `json:"exit_first,omitempty"`
	SuggestPosko *Option  `json:"suggest_posko,omitempty"`
	Avoided      Avoided  `json:"avoided"`
	Warnings     []string `json:"warnings"`
	Disclaimer   string   `json:"disclaimer"`
}

type Input struct {
	Origin  Point
	Mode    string
	Limit   int
	People  int
	Needs   []string
	Heading *float64
	Target  *Point

	TargetName string
}

type candidate struct {
	shelter region.Shelter
	crow    float64
	cell    Cell
	avoids  bool
	height  *float64
	score   float64
	model   float64
	verdict Assessment
}

func (a *Advisor) Advise(ctx context.Context, slug string, in Input) (*Advice, error) {
	origin, mode := in.Origin, in.Mode
	if !ValidMode(mode) {
		return nil, ErrBadMode
	}
	if in.People < 0 || in.People > MaxPeople {
		return nil, ErrBadPeople
	}
	needs, err := CleanNeeds(in.Needs)
	if err != nil {
		return nil, err
	}
	in.Needs = needs
	if in.Heading != nil {
		h, ok := NormalizeHeading(*in.Heading)
		if !ok {
			return nil, ErrBadHeading
		}
		in.Heading = &h
	}
	limit := min(max(in.Limit, 1), MaxLimit)
	pack, err := a.sites.Pack(ctx, slug, "")
	if errors.Is(err, community.ErrNotFound) {
		return nil, ErrRegionNotFound
	}
	if err != nil {
		return nil, err
	}
	if pack.Region == nil || !geo.InIndonesia(origin.Lat, origin.Lng) {
		return nil, ErrOutOfRegion
	}
	if in.Target != nil && !geo.InIndonesia(in.Target.Lat, in.Target.Lng) {
		return nil, ErrOutOfRegion
	}
	local := geo.InBBox(pack.Region.BBox, origin.Lat, origin.Lng)

	select {
	case a.slots <- struct{}{}:
		defer func() { <-a.slots }()
	default:
		return nil, ErrBusy
	}

	var live []region.HazardZone
	if a.Zones != nil {
		live = a.Zones(ctx)
	}
	zones := dangerzone.Near(slices.Concat(pack.HazardZones, live), origin.Lat, origin.Lng, zoneReachKm)
	hazards := hazard.Rings(zones, hazard.RouteKinds)
	var blocked []Ring
	if a.closures != nil {
		reports, err := a.closures.ActiveIn(ctx, [4]float64{
			origin.Lng - closureReachDeg, origin.Lat - closureReachDeg,
			origin.Lng + closureReachDeg, origin.Lat + closureReachDeg,
		})
		if err != nil {
			return nil, err
		}
		for _, c := range reports {
			blocked = append(blocked, hazard.ClosureRing(c.Lat, c.Lng))
		}
	}
	exclude := slices.Concat(hazards, blocked)

	advice := &Advice{
		Region: slug, Mode: mode, Origin: Place{Lat: origin.Lat, Lng: origin.Lng},
		Options: []Option{}, Warnings: []string{}, Disclaimer: Disclaimer,
		Avoided: Avoided{HazardZones: len(hazards), Closures: len(blocked)},
	}
	if !local {
		advice.Warnings = append(advice.Warnings, outsideWarning)
	} else if len(pack.HazardZones) == 0 {
		advice.Warnings = append(advice.Warnings, "Peta zona bahaya belum tersedia. Periksa arahan resmi sebelum memilih rute.")
	}
	inDanger := hazard.InAny(hazards, origin.Lat, origin.Lng)
	dangerAt := -1
	if inDanger {
		dangerAt = len(advice.Warnings)
		advice.Warnings = append(advice.Warnings, dangerWarning)
	} else if in.Heading != nil {
		if km, ok := hazardAhead(hazards, origin, *in.Heading); ok {
			advice.Warnings = append(advice.Warnings, fmt.Sprintf("Arah jalanmu menuju zona bahaya, sekitar %.1f km di depan.", km))
		}
	}

	var cands []*candidate
	if in.Target != nil {
		name := strings.TrimSpace(in.TargetName)
		if name == "" {
			name = targetDefaultName
		}
		cands = []*candidate{{
			shelter: region.Shelter{ID: TargetID, Name: name, Type: TargetID, Lat: in.Target.Lat, Lng: in.Target.Lng, Facilities: []string{}, Active: true},
			crow:    geo.Haversine(origin.Lat, origin.Lng, in.Target.Lat, in.Target.Lng),
		}}
		if hazard.InAny(hazards, in.Target.Lat, in.Target.Lng) {
			advice.Warnings = append(advice.Warnings, targetInDanger)
		}
	} else {
		shelters := pack.Shelters
		if !local {
			shelters = slices.Concat(shelters, a.Points.Near(origin.Lat, origin.Lng, pointReachKm, nationalPoints))
		}
		cands = nearestCandidates(shelters, hazards, origin)
	}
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
			c.verdict = Evaluate(buildFeatures(c, origin, advice.Origin.ElevationM, in))
			c.score = c.verdict.Score
		}
		if a.Ranker != nil {
			aheadKm, ahead := 0.0, false
			if in.Heading != nil {
				aheadKm, ahead = hazardAhead(hazards, origin, *in.Heading)
			}
			for _, c := range reachable {
				f := buildFeatures(c, origin, advice.Origin.ElevationM, in)
				c.model = a.Ranker.Score(rankerVector(f, len(c.shelter.Facilities), c.cell.DistanceM, mode, len(in.Needs), aheadKm, ahead))
			}
		}
		sort.SliceStable(reachable, func(i, j int) bool { return ranksBefore(reachable[i], reachable[j]) })
		advice.Options = a.routes(ctx, slug, mode, origin, reachable, exclude, advice.Origin.ElevationM, limit)
	} else if len(cands) == 0 {
		advice.Warnings = append(advice.Warnings, "Tidak ada posko atau titik kumpul aktif yang bisa dituju.")
	} else {
		advice.Warnings = append(advice.Warnings, "Tidak ada rute jalan yang ditemukan ke posko atau titik kumpul terdekat.")
	}

	hasPosko := in.Target != nil
	for _, o := range advice.Options {
		if o.Destination.Type == "posko" {
			hasPosko = true
		}
	}
	if !hasPosko {
		suggestion, err := a.safePoint(ctx, slug, geo.Indonesia, zones, origin, mode, exclude, advice.Origin.ElevationM)
		if err != nil {
			return nil, err
		}
		var exit *Option
		if inDanger {
			if exit, err = a.exitPoint(ctx, slug, geo.Indonesia, zones, origin, mode, blocked, advice.Origin.ElevationM); err != nil {
				return nil, err
			}
		}
		if exit != nil {
			advice.ExitFirst = true
			advice.Options = append([]Option{*exit}, advice.Options...)
			if len(advice.Options) > limit {
				advice.Options = advice.Options[:limit]
			}
			advice.Warnings[dangerAt] = exitFirstWarning
		}
		if suggestion != nil {
			advice.SuggestPosko = suggestion
			if len(advice.Options) == 0 {
				first := *suggestion
				first.Rank = 1
				advice.Options = []Option{first}
			}
			if exit != nil {
				advice.Warnings = append(advice.Warnings, noPoskoAfterExitWarning)
			} else {
				advice.Warnings = append(advice.Warnings, noPoskoWarning)
			}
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

func ranksBefore(a, b *candidate) bool {
	if a.avoids != b.avoids {
		return a.avoids
	}
	aPosko, bPosko := a.shelter.Type == "posko", b.shelter.Type == "posko"
	if aPosko != bPosko {
		return aPosko
	}
	if a.model != b.model {
		return a.model > b.model
	}
	return a.score < b.score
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
		if c.crow > candidateReachM {
			continue
		}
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

func (a *Advisor) routes(ctx context.Context, slug, mode string, origin Point, ranked []*candidate, exclude []Ring, originHeight *float64, limit int) []Option {
	out := make([]Option, 0, limit)
	for len(ranked) > 0 && len(out) < limit && ctx.Err() == nil {
		batchSize := min(limit-len(out), len(ranked))
		batch := make([]*Option, batchSize)
		var wg sync.WaitGroup
		for i, c := range ranked[:batchSize] {
			wg.Go(func() {
				var ex []Ring
				if c.avoids {
					ex = exclude
				}
				leg, err := a.client.Route(ctx, mode, origin, Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng}, ex)
				if err == nil && len(leg.Coordinates) >= 2 {
					batch[i] = buildOption(slug, c, leg, mode, originHeight, len(exclude) > 0)
				}
			})
		}
		wg.Wait()
		for _, option := range batch {
			if option != nil {
				out = append(out, *option)
			}
		}
		ranked = ranked[batchSize:]
	}
	return out
}

func heightGain(origin, dest *float64) (float64, bool) {
	if origin == nil || dest == nil {
		return 0, false
	}
	return *dest - *origin, true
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
	if strings.Contains(strings.ToLower(s.Description), "belum diverifikasi") {
		warnings = append(warnings, unverifiedWarning)
	}
	reasons = append(reasons, c.verdict.Reasons...)
	warnings = append(warnings, c.verdict.Warnings...)
	return &Option{
		Destination: dest, DistanceM: leg.DistanceM, DurationS: leg.DurationS, AvoidsHazards: c.avoids,
		Score: math.Round(c.score*10) / 10, Reasons: reasons, Warnings: warnings,
		Geometry: Geometry{Type: "LineString", Coordinates: leg.Coordinates},
		Steps:    leg.Steps,
	}
}

func round1(v *float64) *float64 {
	if v == nil {
		return nil
	}
	r := math.Round(*v*10) / 10
	return &r
}
