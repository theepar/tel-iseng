package routing

import (
	"context"
	"math"
	"sort"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

var (
	safeBearings = 10
	safeRadiiKm  = []float64{1.5, 3, 6, 10}

	exitBearings = 16
	exitRadiiKm  = []float64{0.3, 0.6, 0.9, 1.2, 1.6, 2, 2.5, 3, 3.5, 4, 4.5, 5, 5.5, 6, 7, 8, 10, 12, 15, 18, 22}
)

const (
	safeHeightCapMin = 10.0

	exitPerBearing = 2
	exitMarginM    = 250.0

	poskoSiteName   = "Titik aman terdekat"
	poskoSiteReason = "Di luar zona bahaya, cocok untuk membuat posko baru."

	exitName                 = "Titik keluar zona bahaya"
	exitReason               = "Titik terdekat di luar zona bahaya dari posisimu."
	exitAvoidsClosuresReason = "Menghindari jalan yang dilaporkan tertutup."
	exitCrossesClosures      = "Tidak ada rute keluar yang menghindari jalan tertutup yang dilaporkan. Ikuti arahan petugas."
)

type site struct {
	id         string
	name       string
	reason     string
	leavesZone bool
	candidates func(bbox [4]float64, danger []Ring, origin Point) []Point
}

var (
	poskoSite = site{name: poskoSiteName, reason: poskoSiteReason, candidates: safeCandidates}
	exitSite  = site{id: ExitPointID, name: exitName, reason: exitReason, leavesZone: true, candidates: exitCandidates}
)

func offsetKm(origin Point, km, theta float64) Point {
	dLat := km * math.Cos(theta) / 111.32
	dLng := km * math.Sin(theta) / (111.32 * math.Cos(origin.Lat*math.Pi/180))
	return Point{Lat: origin.Lat + dLat, Lng: origin.Lng + dLng}
}

func safeCandidates(bbox [4]float64, danger []Ring, origin Point) []Point {
	var out []Point
	for _, km := range safeRadiiKm {
		for b := 0; b < safeBearings; b++ {
			p := offsetKm(origin, km, 2*math.Pi*float64(b)/float64(safeBearings))
			if !geo.InBBox(bbox, p.Lat, p.Lng) || hazard.InAny(danger, p.Lat, p.Lng) {
				continue
			}
			out = append(out, p)
		}
	}
	return out
}

func clearOf(danger []Ring, p Point, marginM float64) bool {
	if hazard.InAny(danger, p.Lat, p.Lng) {
		return false
	}
	dLat := marginM / 111320
	dLng := marginM / (111320 * math.Cos(p.Lat*math.Pi/180))
	around := [4]Point{{Lat: p.Lat + dLat, Lng: p.Lng}, {Lat: p.Lat - dLat, Lng: p.Lng}, {Lat: p.Lat, Lng: p.Lng + dLng}, {Lat: p.Lat, Lng: p.Lng - dLng}}
	for _, q := range around {
		if hazard.InAny(danger, q.Lat, q.Lng) {
			return false
		}
	}
	return true
}

func exitCandidates(bbox [4]float64, danger []Ring, origin Point) []Point {
	var out []Point
	for b := 0; b < exitBearings; b++ {
		theta := 2 * math.Pi * float64(b) / float64(exitBearings)
		found := 0
		for _, km := range exitRadiiKm {
			p := offsetKm(origin, km, theta)
			if !geo.InBBox(bbox, p.Lat, p.Lng) || !clearOf(danger, p, exitMarginM) {
				continue
			}
			out = append(out, p)
			if found++; found == exitPerBearing {
				break
			}
		}
	}
	return out
}

func (a *Advisor) safePoint(ctx context.Context, slug string, bbox [4]float64, zones []region.HazardZone, origin Point, mode string, exclude []Ring, originHeight *float64) (*Option, error) {
	return a.findSite(ctx, slug, bbox, zones, origin, mode, exclude, originHeight, poskoSite)
}

func (a *Advisor) exitPoint(ctx context.Context, slug string, bbox [4]float64, zones []region.HazardZone, origin Point, mode string, blocked []Ring, originHeight *float64) (*Option, error) {
	return a.findSite(ctx, slug, bbox, zones, origin, mode, blocked, originHeight, exitSite)
}

func (a *Advisor) findSite(ctx context.Context, slug string, bbox [4]float64, zones []region.HazardZone, origin Point, mode string, exclude []Ring, originHeight *float64, spec site) (*Option, error) {
	danger := hazard.Rings(zones, hazard.PoskoKinds)
	if len(danger) == 0 {
		return nil, nil
	}
	targets := spec.candidates(bbox, danger, origin)
	if len(targets) == 0 {
		return nil, nil
	}
	cells, avoids, err := a.reach(ctx, mode, origin, targets, exclude, 1)
	if err != nil {
		return nil, err
	}
	type pick struct {
		idx    int
		height *float64
		score  float64
	}
	var picks []pick
	for i, c := range cells {
		if c.OK {
			picks = append(picks, pick{idx: i})
		}
	}
	if len(picks) == 0 {
		return nil, nil
	}
	points := make([]Point, len(picks))
	for i, p := range picks {
		points[i] = targets[p.idx]
	}
	var heights []*float64
	if originHeight != nil {
		heights, _ = a.client.Heights(ctx, points)
	}
	for i := range picks {
		c := cells[picks[i].idx]
		s := c.DurationS / 60
		if !avoids[picks[i].idx] {
			s += hazardPenaltyMin
		}
		if heights != nil && heights[i] != nil {
			picks[i].height = heights[i]
			gain := *heights[i] - *originHeight
			s -= math.Max(-safeHeightCapMin, math.Min(safeHeightCapMin, gain/10))
		}
		picks[i].score = s
	}
	sort.SliceStable(picks, func(i, j int) bool { return picks[i].score < picks[j].score })

	best := picks[0]
	target := targets[best.idx]
	var ex []Ring
	if avoids[best.idx] {
		ex = exclude
	}
	leg, err := a.client.Route(ctx, mode, origin, target, ex)
	if err != nil {
		return nil, nil
	}
	cand := &candidate{
		shelter: region.Shelter{ID: spec.id, Name: spec.name, Type: "safe_point", Lat: target.Lat, Lng: target.Lng, Active: true},
		cell:    cells[best.idx], avoids: avoids[best.idx] || spec.leavesZone, height: best.height, score: best.score,
	}
	opt := buildOption(slug, cand, leg, mode, originHeight, len(exclude) > 0 && !spec.leavesZone)
	opt.Reasons = append(opt.Reasons, spec.reason)
	if spec.leavesZone {
		opt.AvoidsHazards = false
		if len(exclude) > 0 {
			if avoids[best.idx] {
				opt.Reasons = append(opt.Reasons, exitAvoidsClosuresReason)
			} else {
				opt.Warnings = append(opt.Warnings, exitCrossesClosures)
			}
		}
	}
	return opt, nil
}
