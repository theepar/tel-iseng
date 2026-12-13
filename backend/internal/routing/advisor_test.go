package routing

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

const slug = "magelang-sleman"

type fakeValhalla struct {
	srv *httptest.Server
	mu  sync.Mutex

	matrixRings []int
	routeRings  []int
	noHeights   bool
	noRouteTo   Point
	slope       float64
}

func encodeNum(v int) string {
	v <<= 1
	if v < 0 {
		v = ^v
	}
	var out []byte
	for v >= 0x20 {
		out = append(out, byte((0x20|(v&0x1f))+63))
		v >>= 5
	}
	return string(append(out, byte(v+63)))
}

func encodePolyline6(pts [][2]float64) string {
	var out strings.Builder
	var plat, plng int
	for _, p := range pts {
		lat, lng := int(math.Round(p[1]*1e6)), int(math.Round(p[0]*1e6))
		out.WriteString(encodeNum(lat - plat))
		out.WriteString(encodeNum(lng - plng))
		plat, plng = lat, lng
	}
	return out.String()
}

func fakeRings(body map[string]any) []Ring {
	var out []Ring
	raw, _ := body["exclude_polygons"].([]any)
	for _, r := range raw {
		var ring Ring
		for _, pt := range r.([]any) {
			c := pt.([]any)
			ring = append(ring, [2]float64{c[0].(float64), c[1].(float64)})
		}
		out = append(out, ring)
	}
	return out
}

func point(v any) Point {
	m := v.(map[string]any)
	return Point{Lat: m["lat"].(float64), Lng: m["lon"].(float64)}
}

func newFake(t *testing.T) *fakeValhalla {
	t.Helper()
	f := &fakeValhalla{slope: 100}
	mux := http.NewServeMux()
	decode := func(r *http.Request) map[string]any {
		var body map[string]any
		json.NewDecoder(r.Body).Decode(&body)
		return body
	}
	mux.HandleFunc("POST /sources_to_targets", func(w http.ResponseWriter, r *http.Request) {
		body := decode(r)
		rings := fakeRings(body)
		f.mu.Lock()
		f.matrixRings = append(f.matrixRings, len(rings))
		f.mu.Unlock()
		from := point(body["sources"].([]any)[0])
		row := []map[string]any{}
		for i, tv := range body["targets"].([]any) {
			to := point(tv)
			cell := map[string]any{"from_index": 0, "to_index": i, "time": nil, "distance": nil}
			if !hazard.InAny(rings, from.Lat, from.Lng) && !hazard.InAny(rings, to.Lat, to.Lng) {
				d := geo.Haversine(from.Lat, from.Lng, to.Lat, to.Lng) * 1.3
				cell["time"], cell["distance"] = d/10, d/1000
			}
			row = append(row, cell)
		}
		json.NewEncoder(w).Encode(map[string]any{"sources_to_targets": [][]map[string]any{row}})
	})
	mux.HandleFunc("POST /route", func(w http.ResponseWriter, r *http.Request) {
		body := decode(r)
		rings := fakeRings(body)
		f.mu.Lock()
		f.routeRings = append(f.routeRings, len(rings))
		f.mu.Unlock()
		locs := body["locations"].([]any)
		from, to := point(locs[0]), point(locs[1])
		if to == f.noRouteTo || hazard.InAny(rings, from.Lat, from.Lng) || hazard.InAny(rings, to.Lat, to.Lng) {
			w.WriteHeader(http.StatusBadRequest)
			json.NewEncoder(w).Encode(map[string]any{"error_code": 442, "error": "No path could be found for input"})
			return
		}
		d := geo.Haversine(from.Lat, from.Lng, to.Lat, to.Lng) * 1.3
		shape := encodePolyline6([][2]float64{{from.Lng, from.Lat}, {to.Lng, to.Lat}})
		json.NewEncoder(w).Encode(map[string]any{"trip": map[string]any{
			"summary": map[string]any{"length": d / 1000, "time": d / 10},
			"legs":    []map[string]any{{"shape": shape}},
		}})
	})
	mux.HandleFunc("POST /height", func(w http.ResponseWriter, r *http.Request) {
		body := decode(r)
		out := []any{}
		for _, p := range body["shape"].([]any) {
			if f.noHeights {
				out = append(out, nil)
				continue
			}
			out = append(out, 500-f.slope*(point(p).Lat+7.6))
		}
		json.NewEncoder(w).Encode(map[string]any{"height": out})
	})
	f.srv = httptest.NewServer(mux)
	t.Cleanup(f.srv.Close)
	return f
}

func newAdvisor(t *testing.T) (*Advisor, *fakeValhalla, func(lat, lng float64)) {
	t.Helper()
	regions, err := region.Load("../testdata")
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
	return adv, fake, addClosure
}

var outside = Point{Lat: -7.62, Lng: 110.42}
var insideHazard = Point{Lat: -7.541, Lng: 110.446}

func TestAdviceRanksNearbyDestinationsAndAvoidsHazards(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Options) != 3 || a.Avoided.HazardZones != 1 || a.Avoided.Closures != 0 || len(a.Warnings) != 0 {
		t.Fatalf("advice: %+v", a)
	}
	first := a.Options[0]
	if first.Rank != 1 || !first.AvoidsHazards || first.DistanceM <= 0 || first.DurationS <= 0 ||
		first.Geometry.Type != "LineString" || len(first.Geometry.Coordinates) != 2 {
		t.Fatalf("first option: %+v", first)
	}
	ids := map[string]bool{}
	for _, o := range a.Options {
		ids[o.Destination.ID] = true
	}
	if len(ids) != 3 || !ids["shl-tk-a"] || !ids["shl-barak-1"] || !ids["shl-posko-1"] {
		t.Fatalf("destinations: %v", ids)
	}
	for i, o := range a.Options {
		sameKind := i > 0 && (o.Destination.Type == "posko") == (a.Options[i-1].Destination.Type == "posko")
		if o.Rank != i+1 || (sameKind && o.Score < a.Options[i-1].Score) || (i > 0 && o.Destination.Type == "posko" && a.Options[i-1].Destination.Type != "posko") {
			t.Fatalf("poskos first, then ranked by score: %+v", a.Options)
		}
		if o.Destination.Type == "health" {
			t.Fatalf("a clinic is not an evacuation destination: %+v", o)
		}
	}
	if a.Origin.ElevationM == nil || first.Destination.ElevationM == nil {
		t.Fatalf("elevation: %+v %+v", a.Origin, first.Destination)
	}
	joined := strings.Join(first.Reasons, " | ")
	if !strings.Contains(joined, "jalan kaki") || !strings.Contains(joined, "Menghindari zona bahaya") || !strings.Contains(joined, "Ketinggian") {
		t.Fatalf("reasons: %q", joined)
	}
	var posko *Option
	for i := range a.Options {
		if a.Options[i].Destination.Type == "posko" {
			posko = &a.Options[i]
		}
	}
	if posko == nil || posko.Destination.ForumID != "magelang-sleman:shl-posko-1" {
		t.Fatalf("a posko option links its forum: %+v", posko)
	}
	if len(fake.matrixRings) != 1 || fake.matrixRings[0] != 1 {
		t.Fatalf("one matrix call with the hazard ring: %v", fake.matrixRings)
	}
	for _, n := range fake.routeRings {
		if n != 1 {
			t.Fatalf("every route call carries the hazard ring: %v", fake.routeRings)
		}
	}
}

func TestAdviceContinuesWhenTopDestinationHasNoRoute(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	fake.noRouteTo = Point{Lat: -7.6455, Lng: 110.3951}
	advice, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "pedestrian", Limit: 1})
	if err != nil {
		t.Fatal(err)
	}
	validDestinations := []string{"shl-tk-a", "shl-barak-1"}
	if len(advice.Options) != 1 || !slices.Contains(validDestinations, advice.Options[0].Destination.ID) || !advice.Options[0].AvoidsHazards {
		t.Fatalf("expected the next viable route without relaxing exclusions: %+v", advice.Options)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	if len(fake.routeRings) < 2 || slices.ContainsFunc(fake.routeRings, func(n int) bool { return n != 1 }) {
		t.Fatalf("expected every route request to keep the exclusion: %v", fake.routeRings)
	}
}

func TestHigherGroundWinsWhenTheWalkIsSimilar(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	fake.slope = 1000
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	var first Option
	for _, o := range a.Options {
		if o.Destination.Type != "posko" {
			first = o
			break
		}
	}
	if first.Destination.ID != "shl-barak-1" || !strings.Contains(strings.Join(first.Reasons, " "), "lebih tinggi dari posisimu") {
		t.Fatalf("the shelter on higher ground is preferred and says why: %+v", first)
	}
}

func TestPoskoIsPreferredOverOtherDestinations(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	if a.Options[0].Destination.Type != "posko" || a.Options[0].Destination.ForumID == "" || a.SuggestPosko != nil {
		t.Fatalf("the nearest posko comes first and no new posko is suggested: %+v", a.Options[0])
	}
}

func TestPoskoRanksFirstEvenWhenAnAssemblyPointIsMuchCloser(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	near := Point{Lat: -7.602, Lng: 110.4305}
	a, err := adv.Advise(context.Background(), slug, Input{Origin: near, Mode: "pedestrian", Limit: 3})
	if err != nil {
		t.Fatal(err)
	}
	var posko, assembly *Option
	for i := range a.Options {
		switch a.Options[i].Destination.ID {
		case "shl-posko-1":
			posko = &a.Options[i]
		case "shl-tk-a":
			assembly = &a.Options[i]
		}
	}
	if posko == nil || assembly == nil {
		t.Fatalf("both destinations are reachable: %+v", a.Options)
	}
	if assembly.DurationS >= posko.DurationS || assembly.Score >= posko.Score {
		t.Fatalf("the assembly point is much closer and scores lower: %+v %+v", assembly, posko)
	}
	if a.Options[0].Destination.ID != "shl-posko-1" || posko.Rank >= assembly.Rank {
		t.Fatalf("the posko still ranks first: %+v", a.Options)
	}
}

func TestRanksBeforePutsHazardAvoidanceThenPoskoThenScore(t *testing.T) {
	posko := func(avoids bool, score float64) *candidate {
		return &candidate{shelter: region.Shelter{Type: "posko"}, avoids: avoids, score: score}
	}
	other := func(avoids bool, score float64) *candidate {
		return &candidate{shelter: region.Shelter{Type: "shelter"}, avoids: avoids, score: score}
	}
	cases := []struct {
		name string
		a, b *candidate
		want bool
	}{
		{"safe route beats a posko that crosses a hazard", other(true, 90), posko(false, 5), true},
		{"hazard route never beats a safe one", posko(false, 5), other(true, 90), false},
		{"posko beats a closer shelter", posko(true, 60), other(true, 5), true},
		{"shelter does not beat a posko", other(true, 5), posko(true, 60), false},
		{"same kind orders by score", other(true, 5), other(true, 9), true},
		{"equal candidates keep their order", posko(true, 7), posko(true, 7), false},
	}
	for _, c := range cases {
		if got := ranksBefore(c.a, c.b); got != c.want {
			t.Fatalf("%s: got %v", c.name, got)
		}
	}
}

func TestSafePointIsOutsideEveryDangerZone(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	pack, err := adv.sites.Pack(context.Background(), slug, "")
	if err != nil {
		t.Fatal(err)
	}
	opt, err := adv.safePoint(context.Background(), slug, pack.Region.BBox, pack.HazardZones, insideHazard, "auto", hazard.Rings(pack.HazardZones, hazard.RouteKinds), nil)
	if err != nil || opt == nil {
		t.Fatalf("safe point: %+v %v", opt, err)
	}
	if opt.Destination.Type != "safe_point" || !geo.InBBox(pack.Region.BBox, opt.Destination.Lat, opt.Destination.Lng) {
		t.Fatalf("destination: %+v", opt.Destination)
	}
	if hits := hazard.Check(pack.HazardZones, hazard.PoskoKinds, opt.Destination.Lat, opt.Destination.Lng); len(hits) != 0 {
		t.Fatalf("the safe point must be outside danger zones: %+v", hits)
	}
	if opt.Geometry.Type != "LineString" || opt.DistanceM <= 0 {
		t.Fatalf("the safe point carries a route: %+v", opt)
	}
}

func TestNearestCandidatesMixPoskosAndOthers(t *testing.T) {
	var shelters []region.Shelter
	for i := 0; i < 8; i++ {
		shelters = append(shelters, region.Shelter{ID: "p" + string(rune('a'+i)), Type: "posko", Active: true, Lat: -7.6 - float64(i)*0.01, Lng: 110.4})
		shelters = append(shelters, region.Shelter{ID: "s" + string(rune('a'+i)), Type: "shelter", Active: true, Lat: -7.6 - float64(i)*0.01, Lng: 110.4})
	}
	shelters = append(shelters, region.Shelter{ID: "off", Type: "posko", Active: false, Lat: -7.6, Lng: 110.4})
	got := nearestCandidates(shelters, nil, Point{Lat: -7.6, Lng: 110.4})
	var poskos, others int
	for _, c := range got {
		if c.shelter.ID == "off" {
			t.Fatal("inactive posko must be skipped")
		}
		if c.shelter.Type == "posko" {
			poskos++
		} else {
			others++
		}
	}
	if poskos != NearPoskos || others != NearOthers {
		t.Fatalf("poskos=%d others=%d", poskos, others)
	}
}

func TestClosuresBecomeExclusions(t *testing.T) {
	adv, fake, addClosure := newAdvisor(t)
	addClosure(-7.63, 110.42)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "auto", Limit: 2})
	if err != nil {
		t.Fatal(err)
	}
	if a.Avoided.Closures != 1 || fake.matrixRings[0] != 2 {
		t.Fatalf("a reported closure is excluded: %+v rings=%v", a.Avoided, fake.matrixRings)
	}
}

func TestClosuresOutsideTheRegionAreNotExclusions(t *testing.T) {
	adv, _, addClosure := newAdvisor(t)
	addClosure(-6.2, 106.8)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "auto", Limit: 2})
	if err != nil {
		t.Fatal(err)
	}
	if a.Avoided.Closures != 0 {
		t.Fatalf("a closure in another part of the country is not excluded: %+v", a.Avoided)
	}
}

func TestOriginInsideHazardStillGetsWarnedOptions(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	a, err := adv.Advise(context.Background(), slug, Input{Origin: insideHazard, Mode: "auto", Limit: 2})
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Warnings) != 1 || !strings.Contains(a.Warnings[0], "zona bahaya") {
		t.Fatalf("warn that the user is in a danger zone: %v", a.Warnings)
	}
	if len(a.Options) != 2 {
		t.Fatalf("a way out is still offered: %+v", a.Options)
	}
	for _, o := range a.Options {
		if o.AvoidsHazards || len(o.Warnings) != 1 {
			t.Fatalf("routes from inside a zone cannot avoid it and say so: %+v", o)
		}
	}
}

func TestAdviceWithoutElevationData(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	fake.noHeights = true
	a, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "motorcycle", Limit: 1})
	if err != nil || len(a.Options) != 1 {
		t.Fatalf("%+v %v", a, err)
	}
	if a.Origin.ElevationM != nil || a.Options[0].Destination.ElevationM != nil ||
		strings.Contains(strings.Join(a.Options[0].Reasons, " "), "Ketinggian") || !strings.Contains(a.Options[0].Reasons[0], "bermotor") {
		t.Fatalf("missing elevation is left out: %+v", a.Options[0])
	}
}

func TestAdviceValidation(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	ctx := context.Background()
	if _, err := adv.Advise(ctx, slug, Input{Origin: outside, Mode: "boat", Limit: 3}); !errors.Is(err, ErrBadMode) {
		t.Fatalf("mode: %v", err)
	}
	if _, err := adv.Advise(ctx, "nowhere", Input{Origin: outside, Mode: "auto", Limit: 3}); !errors.Is(err, ErrRegionNotFound) {
		t.Fatalf("region: %v", err)
	}
	if _, err := adv.Advise(ctx, slug, Input{Origin: Point{Lat: 0, Lng: 0}, Mode: "auto", Limit: 3}); !errors.Is(err, ErrOutOfRegion) {
		t.Fatalf("bbox: %v", err)
	}
}

func TestAdviceWhenValhallaIsDown(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	fake.srv.Close()
	if _, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "auto", Limit: 3}); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("a dead upstream is reported as unavailable: %v", err)
	}
}

func TestBusyWhenAllSlotsTaken(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	for range cap(adv.slots) {
		adv.slots <- struct{}{}
	}
	if _, err := adv.Advise(context.Background(), slug, Input{Origin: outside, Mode: "auto", Limit: 3}); !errors.Is(err, ErrBusy) {
		t.Fatalf("no free slot: %v", err)
	}
}

func TestPolylineRoundTrip(t *testing.T) {
	in := [][2]float64{{110.419534, -7.620046}, {110.429988, -7.601213}, {110.3951, -7.6455}}
	out := decodePolyline6(encodePolyline6(in))
	if len(out) != len(in) {
		t.Fatalf("%v", out)
	}
	for i := range in {
		if math.Abs(out[i][0]-in[i][0]) > 1e-6 || math.Abs(out[i][1]-in[i][1]) > 1e-6 {
			t.Fatalf("%v != %v", out, in)
		}
	}
}

func TestPointInRing(t *testing.T) {
	ring := hazard.ClosureRing(-7.6, 110.4)
	if !hazard.InRing(ring, -7.6, 110.4) || hazard.InRing(ring, -7.6, 110.41) || hazard.InRing(ring, -7.61, 110.4) {
		t.Fatal("point in ring")
	}
}
