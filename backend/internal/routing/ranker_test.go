package routing

import (
	"encoding/json"
	"math"
	"os"
	"slices"
	"testing"
)

func TestRankerMatchesTrainingExport(t *testing.T) {
	r, err := DefaultRanker()
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile("testdata/ranker_golden.json")
	if err != nil {
		t.Fatal(err)
	}
	var golden struct {
		Names     []string `json:"feature_names"`
		Tolerance float64  `json:"tolerance"`
		Cases     []struct {
			ID     string     `json:"id"`
			Values []*float64 `json:"values"`
			Score  float64    `json:"expected_score"`
		} `json:"cases"`
	}
	if err := json.Unmarshal(data, &golden); err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(golden.Names, rankerFeatures) || len(golden.Cases) == 0 {
		t.Fatal("golden vectors do not match the feature list")
	}
	for _, c := range golden.Cases {
		x := make([]float64, len(c.Values))
		for i, v := range c.Values {
			x[i] = math.NaN()
			if v != nil {
				x[i] = *v
			}
		}
		if got := r.Score(x); math.Abs(got-c.Score) > golden.Tolerance {
			t.Errorf("%s: score %v, want %v", c.ID, got, c.Score)
		}
	}
}

func TestLoadRankerRejectsOtherFeatures(t *testing.T) {
	for _, data := range []string{"", "{}", `{"feature_names":["duration_min"],"impute":[0],"folded":{"coefficients":[1]}}`} {
		if _, err := LoadRanker([]byte(data)); err == nil {
			t.Errorf("accepted %q", data)
		}
	}
}

func TestRankerVectorFollowsFeatureOrder(t *testing.T) {
	x := rankerVector(Features{DurationMin: 7, Type: "assembly_point", People: 4, Capacity: 2}, 3, 2500, "pedestrian", 1, 0, false)
	if len(x) != len(rankerFeatures) {
		t.Fatalf("len %d", len(x))
	}
	want := map[string]float64{
		"duration_min": 7, "distance_km": 2.5, "mode_pedestrian": 1, "type_assembly_point": 1,
		"capacity_over_people": 0.5, "capacity_shortfall": 0.5, "facilities_count": 3, "hazard_ahead_km": 3,
	}
	for name, v := range want {
		if got := x[slices.Index(rankerFeatures, name)]; got != v {
			t.Errorf("%s = %v, want %v", name, got, v)
		}
	}
}

func TestRankerReordersOnlyWithinTier(t *testing.T) {
	safeLow := &candidate{avoids: true, score: 1, model: -1}
	safeHigh := &candidate{avoids: true, score: 9, model: 5}
	unsafeHigh := &candidate{avoids: false, score: 0, model: 100}
	if !ranksBefore(safeHigh, safeLow) || ranksBefore(safeLow, safeHigh) {
		t.Error("higher model score must come first")
	}
	if ranksBefore(unsafeHigh, safeLow) {
		t.Error("a hazard route must never pass a safe one")
	}
}
