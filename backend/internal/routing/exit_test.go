package routing

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func fixtureWithout(t *testing.T, drop func(region.Shelter) bool) string {
	t.Helper()
	src := filepath.Join("..", "testdata", "regions", slug)
	root := t.TempDir()
	dst := filepath.Join(root, "regions", slug)
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	read := func(name string) []byte {
		raw, err := os.ReadFile(filepath.Join(src, name))
		if err != nil {
			t.Fatal(err)
		}
		return raw
	}
	var all []region.Shelter
	if err := json.Unmarshal(read("shelters.json"), &all); err != nil {
		t.Fatal(err)
	}
	kept := []region.Shelter{}
	dropped := map[string]bool{}
	for _, s := range all {
		if drop(s) {
			dropped[s.ID] = true
		} else {
			kept = append(kept, s)
		}
	}
	var routes struct {
		Type     string `json:"type"`
		Features []struct {
			Properties map[string]any  `json:"properties"`
			Geometry   json.RawMessage `json:"geometry"`
			Type       string          `json:"type"`
		} `json:"features"`
	}
	if err := json.Unmarshal(read("routes.geojson"), &routes); err != nil {
		t.Fatal(err)
	}
	features := routes.Features[:0]
	for _, f := range routes.Features {
		if id, _ := f.Properties["to_shelter"].(string); !dropped[id] {
			features = append(features, f)
		}
	}
	routes.Features = features
	write := func(name string, v any) {
		raw, err := json.Marshal(v)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dst, name), raw, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("shelters.json", kept)
	write("routes.geojson", routes)
	for _, name := range []string{"contacts.json", "hazard_zones.geojson", "region.json"} {
		if err := os.WriteFile(filepath.Join(dst, name), read(name), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func advisorWithoutPoskos(t *testing.T) (*Advisor, func(lat, lng float64)) {
	t.Helper()
	regions, err := region.Load(fixtureWithout(t, func(s region.Shelter) bool { return s.Type == "posko" }))
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "r.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	fake := newFake(t)
	adv := NewAdvisor(community.NewStore(db, regions), closures.NewStore(db, regions), NewClient(fake.srv.URL))
	addClosure := func(lat, lng float64) {
		if _, err := db.Exec(`INSERT INTO road_closures (id, region_slug, kind, lat, lng, state, seq, created_at, updated_at, expires_at)
			VALUES ('c1', ?, 'blocked', ?, ?, 'active', 1, 1, 1, 9999999999)`, slug, lat, lng); err != nil {
			t.Fatal(err)
		}
	}
	return adv, addClosure
}

func dangerRings(t *testing.T, adv *Advisor) []Ring {
	t.Helper()
	pack, err := adv.sites.Pack(context.Background(), slug, "")
	if err != nil {
		t.Fatal(err)
	}
	return hazard.Rings(pack.HazardZones, hazard.PoskoKinds)
}

var nearSouthEdge = Point{Lat: -7.5855, Lng: 110.446}

func TestInsideZoneWithoutPoskoPutsTheWayOutFirst(t *testing.T) {
	adv, _ := advisorWithoutPoskos(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if !a.ExitFirst || len(a.Options) < 2 {
		t.Fatalf("leave the zone first, then the shelters: %+v", a)
	}
	exit := a.Options[0]
	if exit.Rank != 1 || exit.Destination.Type != "safe_point" || exit.Destination.ID != ExitPointID ||
		exit.Destination.Name != exitName || exit.AvoidsHazards || exit.DistanceM <= 0 || len(exit.Geometry.Coordinates) < 2 {
		t.Fatalf("the exit is option 1: %+v", exit)
	}
	if hazard.InAny(dangerRings(t, adv), exit.Destination.Lat, exit.Destination.Lng) {
		t.Fatalf("the exit must lie outside every danger zone: %+v", exit.Destination)
	}
	for i, o := range a.Options[1:] {
		if o.Rank != i+2 || o.Destination.Type == "posko" || o.Destination.Type == "safe_point" {
			t.Fatalf("shelters follow the exit: %+v", a.Options)
		}
	}
	if len(a.Warnings) == 0 || a.Warnings[0] != exitFirstWarning {
		t.Fatalf("the first warning says to leave the zone before looking for a posko: %v", a.Warnings)
	}
	if strings.Contains(strings.Join(a.Warnings, " "), dangerWarning) {
		t.Fatalf("the generic danger warning is replaced: %v", a.Warnings)
	}
	if a.SuggestPosko == nil || a.SuggestPosko.Destination.Type != "safe_point" {
		t.Fatalf("a place for a new posko is still suggested for after the exit: %+v", a.SuggestPosko)
	}
	if !strings.Contains(strings.Join(a.Warnings, " "), noPoskoAfterExitWarning) {
		t.Fatalf("the posko hint says to wait until it is safe: %v", a.Warnings)
	}
}

func TestExitIsNearerThanThePoskoSuggestion(t *testing.T) {
	adv, _ := advisorWithoutPoskos(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: nearSouthEdge, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if !a.ExitFirst || a.SuggestPosko == nil {
		t.Fatalf("exit first with a posko suggestion: %+v", a)
	}
	if a.Options[0].DistanceM >= a.SuggestPosko.DistanceM {
		t.Fatalf("the exit is the nearest way out, closer than the posko site: %d vs %d", a.Options[0].DistanceM, a.SuggestPosko.DistanceM)
	}
	exit := a.Options[0].Destination
	if km := geo.Haversine(nearSouthEdge.Lat, nearSouthEdge.Lng, exit.Lat, exit.Lng) / 1000; km > 1.2 {
		t.Fatalf("an exit this close to the edge is within about a kilometre: %.2f km", km)
	}
}

func TestExitKeepsAMarginFromTheZone(t *testing.T) {
	adv, _ := advisorWithoutPoskos(t)
	danger := dangerRings(t, adv)
	pack, err := adv.sites.Pack(context.Background(), slug, "")
	if err != nil {
		t.Fatal(err)
	}
	points := exitCandidates(pack.Region.BBox, danger, nearSouthEdge)
	if len(points) == 0 {
		t.Fatal("expected exit candidates")
	}
	for _, p := range points {
		if !clearOf(danger, p, exitMarginM) {
			t.Fatalf("candidate too close to the zone edge: %+v", p)
		}
		if !geo.InBBox(pack.Region.BBox, p.Lat, p.Lng) {
			t.Fatalf("candidate outside the region: %+v", p)
		}
	}
	for _, p := range exitCandidates(pack.Region.BBox, danger, insideHazard) {
		if hazard.InAny(danger, p.Lat, p.Lng) {
			t.Fatalf("candidate inside a danger zone: %+v", p)
		}
	}
}

func TestExitFirstStaysWithinTheLimit(t *testing.T) {
	adv, _ := advisorWithoutPoskos(t)
	for _, limit := range []int{1, 2, 5} {
		a, err := adv.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "pedestrian", Limit: limit})
		if err != nil {
			t.Fatal(err)
		}
		if !a.ExitFirst || len(a.Options) == 0 || len(a.Options) > limit || a.Options[0].Destination.ID != ExitPointID {
			t.Fatalf("limit %d keeps the exit as option 1 and never exceeds the limit: %+v", limit, a.Options)
		}
	}
}

func TestInsideZoneWithAPoskoDoesNotForceTheExit(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "auto", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if a.ExitFirst || a.SuggestPosko != nil {
		t.Fatalf("with a reachable posko the posko stays the goal: %+v", a)
	}
	for _, o := range a.Options {
		if o.Destination.ID == ExitPointID {
			t.Fatalf("no exit point when a posko is reachable: %+v", a.Options)
		}
	}
	if len(a.Warnings) == 0 || a.Warnings[0] != dangerWarning {
		t.Fatalf("the generic danger warning stays: %v", a.Warnings)
	}
}

func TestOutsideZoneWithoutPoskoIsNotExitFirst(t *testing.T) {
	adv, _ := advisorWithoutPoskos(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if a.ExitFirst {
		t.Fatalf("outside every zone there is nothing to exit: %+v", a)
	}
	if a.SuggestPosko == nil || strings.Contains(strings.Join(a.Warnings, " "), exitFirstWarning) {
		t.Fatalf("the posko suggestion keeps its own wording: %+v %v", a.SuggestPosko, a.Warnings)
	}
	if !strings.Contains(strings.Join(a.Warnings, " "), noPoskoWarning) {
		t.Fatalf("expected the no-posko warning: %v", a.Warnings)
	}
	for _, o := range a.Options {
		if o.Destination.ID == ExitPointID {
			t.Fatalf("no exit point outside the zone: %+v", a.Options)
		}
	}
}

func TestExitRespectsReportedClosures(t *testing.T) {
	baseline, _ := advisorWithoutPoskos(t)
	first, err := baseline.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "auto", Limit: 3})
	if err != nil || !first.ExitFirst {
		t.Fatalf("baseline: %+v %v", first, err)
	}
	was := first.Options[0].Destination
	adv, addClosure := advisorWithoutPoskos(t)
	addClosure(was.Lat, was.Lng)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "auto", Limit: 3})
	if err != nil || !a.ExitFirst {
		t.Fatalf("with a closure: %+v %v", a, err)
	}
	now := a.Options[0].Destination
	if a.Avoided.Closures != 1 || (now.Lat == was.Lat && now.Lng == was.Lng) {
		t.Fatalf("the exit moves away from the reported closure: was %+v now %+v avoided %+v", was, now, a.Avoided)
	}
}

func TestExitFirstIsOnlyInTheJSONWhenSet(t *testing.T) {
	raw, err := json.Marshal(Advice{Options: []Option{}, Warnings: []string{}})
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "exit_first") {
		t.Fatalf("absent when false: %s", raw)
	}
	raw, err = json.Marshal(Advice{ExitFirst: true, Options: []Option{}, Warnings: []string{}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"exit_first":true`) {
		t.Fatalf("present when true: %s", raw)
	}
}
