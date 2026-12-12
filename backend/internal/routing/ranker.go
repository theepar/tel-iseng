package routing

import (
	_ "embed"
	"encoding/json"
	"errors"
	"math"
	"slices"
)

//go:embed ranker.json
var rankerJSON []byte

const noHazardAheadKm = HeadingHazardKm

var rankerFeatures = []string{
	"duration_min", "distance_km", "mode_pedestrian", "avoids_hazards", "type_posko", "type_shelter",
	"type_assembly_point", "capacity", "capacity_known", "people", "capacity_over_people", "capacity_shortfall",
	"needs_count", "needs_met", "missing_critical", "missing_other", "facilities_unknown", "facilities_count",
	"has_heading", "heading_diff_deg", "has_hazard_ahead", "hazard_ahead_km", "has_height", "height_gain_m",
}

type Ranker struct {
	coef      []float64
	impute    []float64
	intercept float64
}

var ErrBadRanker = errors.New("bad_ranker_model")

func LoadRanker(data []byte) (*Ranker, error) {
	var doc struct {
		Names  []string  `json:"feature_names"`
		Impute []float64 `json:"impute"`
		Folded struct {
			Coefficients []float64 `json:"coefficients"`
			Intercept    float64   `json:"intercept"`
		} `json:"folded"`
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		return nil, ErrBadRanker
	}
	n := len(rankerFeatures)
	if !slices.Equal(doc.Names, rankerFeatures) || len(doc.Impute) != n || len(doc.Folded.Coefficients) != n {
		return nil, ErrBadRanker
	}
	return &Ranker{coef: doc.Folded.Coefficients, impute: doc.Impute, intercept: doc.Folded.Intercept}, nil
}

func DefaultRanker() (*Ranker, error) {
	return LoadRanker(rankerJSON)
}

func (r *Ranker) Score(x []float64) float64 {
	s := r.intercept
	for i, v := range x {
		if math.IsNaN(v) {
			v = r.impute[i]
		}
		s += r.coef[i] * v
	}
	return s
}

func flag(b bool) float64 {
	if b {
		return 1
	}
	return 0
}

func rankerVector(f Features, facilities int, distanceM float64, mode string, needs int, aheadKm float64, ahead bool) []float64 {
	known := f.Capacity > 0
	over, shortfall := -1.0, 0.0
	if known && f.People > 0 {
		over = float64(f.Capacity) / float64(f.People)
		shortfall = math.Max(0, 1-over)
	}
	if !ahead {
		aheadKm = noHazardAheadKm
	}
	return []float64{
		f.DurationMin,
		distanceM / 1000,
		flag(mode == "pedestrian"),
		flag(f.AvoidsHazards),
		flag(f.Type == "posko"),
		flag(f.Type == "shelter"),
		flag(f.Type == "assembly_point"),
		float64(f.Capacity),
		flag(known),
		float64(f.People),
		over,
		shortfall,
		float64(needs),
		float64(len(f.NeedsMet)),
		float64(f.MissingCritical),
		float64(f.MissingOther),
		flag(f.FacilitiesUnknown),
		float64(facilities),
		flag(f.HasHeading),
		f.HeadingDiffDeg,
		flag(ahead),
		aheadKm,
		flag(f.HasHeight),
		f.HeightGainM,
	}
}
