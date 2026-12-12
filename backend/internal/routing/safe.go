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
)

const safeHeightCapMin = 10.0

func safeCandidates(bbox [4]float64, danger []Ring, origin Point) []Point {
	var out []Point
	for _, km := range safeRadiiKm {
		for b := 0; b < safeBearings; b++ {
			theta := 2 * math.Pi * float64(b) / float64(safeBearings)
			dLat := km * math.Cos(theta) / 111.32
			dLng := km * math.Sin(theta) / (111.32 * math.Cos(origin.Lat*math.Pi/180))
			p := Point{Lat: origin.Lat + dLat, Lng: origin.Lng + dLng}
			if !geo.InBBox(bbox, p.Lat, p.Lng) || hazard.InAny(danger, p.Lat, p.Lng) {
				continue
			}
			out = append(out, p)
		}
	}
	return out
}

func (a *Advisor) safePoint(ctx context.Context, slug string, bbox [4]float64, zones []region.HazardZone, origin Point, mode string, exclude []Ring, originHeight *float64) (*Option, error) {
	danger := hazard.Rings(zones, hazard.PoskoKinds)
	if len(danger) == 0 {
		return nil, nil
	}
	targets := safeCandidates(bbox, danger, origin)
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
		shelter: region.Shelter{Name: "Titik aman terdekat", Type: "safe_point", Lat: target.Lat, Lng: target.Lng, Active: true},
		cell:    cells[best.idx], avoids: avoids[best.idx], height: best.height, score: best.score,
	}
	opt := buildOption(slug, cand, leg, mode, originHeight, len(exclude) > 0)
	opt.Reasons = append(opt.Reasons, "Di luar zona bahaya, cocok untuk membuat posko baru.")
	return opt, nil
}
