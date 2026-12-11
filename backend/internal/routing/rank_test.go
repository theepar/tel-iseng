package routing

import (
	"context"
	"errors"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func near(a, b float64) bool { return math.Abs(a-b) < 1e-9 }

func legacyScore(f Features) float64 {
	s := f.DurationMin
	if !f.AvoidsHazards {
		s += 120
	}
	switch f.Type {
	case "assembly_point":
		s += 3
	}
	if f.HasHeight {
		s -= math.Max(-10, math.Min(15, f.HeightGainM/10))
	}
	return s
}

func TestEvaluateWithoutNewParametersKeepsTheOldScore(t *testing.T) {
	for _, typ := range []string{"posko", "shelter", "assembly_point", "safe_point"} {
		for _, avoids := range []bool{true, false} {
			for _, gain := range []float64{-200, -50, 0, 37.5, 90, 400} {
				for _, has := range []bool{true, false} {
					f := Features{DurationMin: 12.34, AvoidsHazards: avoids, Type: typ, HasHeight: has, HeightGainM: gain, Capacity: 40}
					got := Evaluate(f)
					if got.Score != legacyScore(f) || got.Reasons != nil || got.Warnings != nil {
						t.Fatalf("%+v: %+v want score %v and no extra text", f, got, legacyScore(f))
					}
				}
			}
		}
	}
}

func TestEvaluateCapacity(t *testing.T) {
	cases := []struct {
		name             string
		capacity, people int
		penalty          float64
		reasons          []string
		warnings         []string
	}{
		{"people not given", 50, 0, 0, nil, nil},
		{"capacity equals people", 100, 100, 0, []string{"Muat untuk 100 orang."}, nil},
		{"capacity above people", 800, 100, 0, []string{"Muat untuk 100 orang."}, nil},
		{"capacity one short", 99, 100, 30 * (1 - 99.0/100), nil, []string{"Kapasitas 99 orang mungkin tidak cukup untuk 100 orang."}},
		{"half capacity", 50, 100, 15, nil, []string{"Kapasitas 50 orang mungkin tidak cukup untuk 100 orang."}},
		{"tiny capacity", 1, 500, 30 * (1 - 1.0/500), nil, []string{"Kapasitas 1 orang mungkin tidak cukup untuk 500 orang."}},
		{"unknown capacity", 0, 10, 0, nil, []string{"Kapasitas belum diketahui."}},
		{"unknown capacity without people", 0, 0, 0, nil, nil},
	}
	for _, c := range cases {
		f := Features{DurationMin: 10, AvoidsHazards: true, Type: "shelter", Capacity: c.capacity, People: c.people}
		got := Evaluate(f)
		if !near(got.Score, 10+c.penalty) || !reflect.DeepEqual(got.Reasons, c.reasons) || !reflect.DeepEqual(got.Warnings, c.warnings) {
			t.Errorf("%s: %+v, want penalty %v reasons %q warnings %q", c.name, got, c.penalty, c.reasons, c.warnings)
		}
	}
}

func TestEvaluateNeeds(t *testing.T) {
	cases := []struct {
		name     string
		f        Features
		penalty  float64
		reasons  []string
		warnings []string
	}{
		{"all present", Features{NeedsMet: []string{"water", "toilet"}}, 0, []string{"Fasilitas sesuai kebutuhan: water, toilet."}, nil},
		{"missing accessible", Features{NeedsMissing: []string{"accessible"}, MissingCritical: 1}, 25, nil, []string{"Tidak tersedia: accessible."}},
		{"missing medical", Features{NeedsMissing: []string{"medical"}, MissingCritical: 1}, 25, nil, []string{"Tidak tersedia: medical."}},
		{"missing water", Features{NeedsMissing: []string{"water"}, MissingOther: 1}, 6, nil, []string{"Tidak tersedia: water."}},
		{"missing one of each", Features{
			NeedsMet: []string{"power"}, NeedsMissing: []string{"accessible", "kitchen", "toilet"}, MissingCritical: 1, MissingOther: 2,
		}, 37, []string{"Fasilitas sesuai kebutuhan: power."}, []string{"Tidak tersedia: accessible, kitchen, toilet."}},
		{"all six missing", Features{
			NeedsMissing: Needs, MissingCritical: 2, MissingOther: 4,
		}, 74, nil, []string{"Tidak tersedia: accessible, water, toilet, kitchen, power, medical."}},
	}
	for _, c := range cases {
		c.f.DurationMin, c.f.AvoidsHazards, c.f.Type = 10, true, "shelter"
		got := Evaluate(c.f)
		if !near(got.Score, 10+c.penalty) || !reflect.DeepEqual(got.Reasons, c.reasons) || !reflect.DeepEqual(got.Warnings, c.warnings) {
			t.Errorf("%s: %+v, want penalty %v reasons %q warnings %q", c.name, got, c.penalty, c.reasons, c.warnings)
		}
	}
}

func TestEvaluateHeading(t *testing.T) {
	const behind = "Tujuan ada di belakang arah jalanmu."
	cases := []struct {
		diff    float64
		penalty float64
		warns   bool
	}{
		{0, 0, false},
		{30, 0, false},
		{60, 0, false},
		{60.5, 8 * 0.5 / 120, false},
		{90, 2, false},
		{120, 4, false},
		{120.01, 8 * 60.01 / 120, true},
		{150, 6, true},
		{180, 8, true},
	}
	for _, c := range cases {
		got := Evaluate(Features{DurationMin: 10, AvoidsHazards: true, Type: "shelter", HasHeading: true, HeadingDiffDeg: c.diff})
		if !near(got.Score, 10+c.penalty) || slices.Contains(got.Warnings, behind) != c.warns {
			t.Errorf("diff %v: %+v, want penalty %v warning %v", c.diff, got, c.penalty, c.warns)
		}
	}
	got := Evaluate(Features{DurationMin: 10, AvoidsHazards: true, Type: "shelter", HeadingDiffDeg: 180})
	if got.Score != 10 || got.Warnings != nil {
		t.Fatalf("a diff without a heading is ignored: %+v", got)
	}
}

func TestEvaluateStacksEveryPenalty(t *testing.T) {
	got := Evaluate(Features{
		DurationMin: 10, Type: "assembly_point", Capacity: 50, People: 100,
		NeedsMissing: []string{"medical", "water"}, MissingCritical: 1, MissingOther: 1,
		HasHeading: true, HeadingDiffDeg: 180,
	})
	want := 10 + hazardPenaltyMin + assemblyPenaltyMin + 15 + 25 + 6 + 8
	if !near(got.Score, want) || len(got.Warnings) != 3 {
		t.Fatalf("%+v want score %v", got, want)
	}
}

func TestBearingAndAngleDifference(t *testing.T) {
	o := Point{Lat: -7.6, Lng: 110.4}
	bearings := []struct {
		to   Point
		want float64
	}{
		{Point{Lat: -7.5, Lng: 110.4}, 0},
		{Point{Lat: -7.6, Lng: 110.5}, 90},
		{Point{Lat: -7.7, Lng: 110.4}, 180},
		{Point{Lat: -7.6, Lng: 110.3}, 270},
	}
	for _, c := range bearings {
		if got := bearingDeg(o, c.to); math.Abs(got-c.want) > 0.1 {
			t.Errorf("bearing to %+v = %v, want %v", c.to, got, c.want)
		}
	}
	diffs := []struct{ a, b, want float64 }{
		{0, 0, 0}, {0, 360, 0}, {350, 10, 20}, {10, 350, 20}, {0, 180, 180}, {90, 270, 180},
		{359, 1, 2}, {179, 1, 178}, {181, 1, 180}, {270, 100, 170},
	}
	for _, c := range diffs {
		if got := angleDiffDeg(c.a, c.b); !near(got, c.want) {
			t.Errorf("diff(%v, %v) = %v, want %v", c.a, c.b, got, c.want)
		}
	}
}

func TestBearingWrapsAcrossNorth(t *testing.T) {
	origin := Point{Lat: -7.6, Lng: 110.4}
	c := &candidate{shelter: region.Shelter{Type: "shelter", Lat: -7.5, Lng: 110.4 + 0.0176}, avoids: true}
	north := bearingDeg(origin, Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng})
	if north < 9 || north > 11 {
		t.Fatalf("setup: destination should be about 10 degrees east of north, got %v", north)
	}
	for _, c2 := range []struct{ heading, want float64 }{{350, 20}, {0, 10}, {10, 0}, {190, 180}, {185, 175}} {
		h := c2.heading
		f := buildFeatures(c, origin, nil, Input{Heading: &h})
		if !f.HasHeading || math.Abs(f.HeadingDiffDeg-c2.want) > 1 {
			t.Errorf("heading %v: diff %v, want about %v", c2.heading, f.HeadingDiffDeg, c2.want)
		}
	}
	if f := buildFeatures(c, origin, nil, Input{}); f.HasHeading {
		t.Fatal("no heading, no heading feature")
	}
}

func TestNormalizeHeading(t *testing.T) {
	cases := []struct {
		in   float64
		want float64
		ok   bool
	}{
		{0, 0, true}, {360, 0, true}, {359.9, 359.9, true}, {180, 180, true}, {0.1, 0.1, true},
		{-0.1, 0, false}, {360.1, 0, false}, {-1, 0, false}, {720, 0, false},
		{math.NaN(), 0, false}, {math.Inf(1), 0, false}, {math.Inf(-1), 0, false},
	}
	for _, c := range cases {
		if got, ok := NormalizeHeading(c.in); got != c.want || ok != c.ok {
			t.Errorf("NormalizeHeading(%v) = %v %v, want %v %v", c.in, got, ok, c.want, c.ok)
		}
	}
}

func TestParseNeeds(t *testing.T) {
	good := []struct {
		in   string
		want []string
	}{
		{"accessible", []string{"accessible"}},
		{"water,toilet", []string{"water", "toilet"}},
		{" Water , MEDICAL ", []string{"water", "medical"}},
		{"water,water,toilet,water", []string{"water", "toilet"}},
		{"accessible,water,toilet,kitchen,power,medical", []string{"accessible", "water", "toilet", "kitchen", "power", "medical"}},
		{"medical,accessible,medical", []string{"medical", "accessible"}},
	}
	for _, c := range good {
		if got, err := ParseNeeds(c.in); err != nil || !reflect.DeepEqual(got, c.want) {
			t.Errorf("%q: %v %v, want %v", c.in, got, err, c.want)
		}
	}
	for _, in := range []string{"", ",", "water,", ",water", "water,,toilet", " ", "wifi", "water,wifi", "water toilet", "accessible;water"} {
		if got, err := ParseNeeds(in); !errors.Is(err, ErrBadNeeds) || got != nil {
			t.Errorf("%q: %v %v, want bad_needs", in, got, err)
		}
	}
	long := strings.Repeat("water,", 40) + "toilet"
	if got, err := ParseNeeds(long); err != nil || len(got) != 2 {
		t.Errorf("duplicates collapse before the limit: %v %v", got, err)
	}
	if got, err := CleanNeeds(nil); got != nil || err != nil {
		t.Errorf("no needs: %v %v", got, err)
	}
}

func squareAround(lat, lng, half float64) Ring {
	return Ring{{lng - half, lat - half}, {lng + half, lat - half}, {lng + half, lat + half}, {lng - half, lat + half}, {lng - half, lat - half}}
}

func TestHazardAhead(t *testing.T) {
	zone := []Ring{squareAround(-7.585, 110.42, 0.005)}
	at := func(lat float64) Point { return Point{Lat: lat, Lng: 110.42} }
	cases := []struct {
		name    string
		origin  Point
		heading float64
		found   bool
		km      float64
	}{
		{"straight at it", at(-7.61), 0, true, 2.2},
		{"zone fills part of the cone", at(-7.61), 55, true, 2.25},
		{"zone outside the cone", at(-7.61), 65, false, 0},
		{"other side, zone in the cone", at(-7.61), 305, true, 2.25},
		{"other side, zone outside the cone", at(-7.61), 295, false, 0},
		{"cone wraps across north", at(-7.61), 350, true, 2.2},
		{"away from it", at(-7.61), 180, false, 0},
		{"edge beyond 3 km", at(-7.6175), 0, false, 0},
		{"edge just inside 3 km", at(-7.616), 0, true, 2.9},
		{"coming from the north", at(-7.56), 180, true, 2.2},
	}
	for _, c := range cases {
		km, ok := hazardAhead(zone, c.origin, c.heading)
		if ok != c.found || (ok && math.Abs(km-c.km) > 0.1) {
			t.Errorf("%s: %v %v, want %v %v", c.name, km, ok, c.found, c.km)
		}
	}
	if _, ok := hazardAhead(nil, at(-7.61), 0); ok {
		t.Error("no hazards, no warning")
	}
	two := []Ring{squareAround(-7.585, 110.42, 0.005), squareAround(-7.595, 110.42, 0.005)}
	if km, ok := hazardAhead(two, at(-7.61), 0); !ok || math.Abs(km-1.1) > 0.1 {
		t.Errorf("the closest edge ahead wins: %v %v", km, ok)
	}
}

func TestHazardAheadMeasuresTheEdgeOfALargeZone(t *testing.T) {
	big := []Ring{{{110.397, -7.587}, {110.495, -7.587}, {110.495, -7.495}, {110.397, -7.495}, {110.397, -7.587}}}
	origin := Point{Lat: -7.597, Lng: 110.446}
	km, ok := hazardAhead(big, origin, 0)
	if !ok || math.Abs(km-1.1) > 0.1 {
		t.Fatalf("1.1 km below a zone 10 km wide: %v %v", km, ok)
	}
	if _, ok := hazardAhead(big, origin, 180); ok {
		t.Error("heading away from a large zone")
	}
	if _, ok := hazardAhead(big, Point{Lat: -7.62, Lng: 110.446}, 0); ok {
		t.Error("an edge 3.3 km away is beyond the limit")
	}
	open := big[0][:4]
	if km, ok := hazardAhead([]Ring{open}, origin, 0); !ok || math.Abs(km-1.1) > 0.1 {
		t.Errorf("an unclosed ring works too: %v %v", km, ok)
	}
	if _, ok := hazardAhead([]Ring{{}, {{110.4, -7.5}}}, origin, 0); ok {
		t.Error("degenerate rings do not warn")
	}
}

func TestHeadingIgnoredWhenTheDestinationIsTheOrigin(t *testing.T) {
	origin := Point{Lat: -7.6, Lng: 110.4}
	south := 180.0
	for _, c := range []struct {
		name   string
		dLat   float64
		wantOn bool
	}{
		{"same point", 0, false},
		{"about 11 m away", 0.0001, false},
		{"about 22 m away", 0.0002, false},
		{"about 44 m away", 0.0004, true},
	} {
		cand := &candidate{shelter: region.Shelter{Type: "posko", Lat: origin.Lat + c.dLat, Lng: origin.Lng}, avoids: true}
		f := buildFeatures(cand, origin, nil, Input{Heading: &south})
		got := Evaluate(f)
		if f.HasHeading != c.wantOn || slices.Contains(got.Warnings, "Tujuan ada di belakang arah jalanmu.") != c.wantOn {
			t.Errorf("%s: %+v %+v", c.name, f, got)
		}
		if !c.wantOn && !near(got.Score, Evaluate(buildFeatures(cand, origin, nil, Input{})).Score) {
			t.Errorf("%s: no heading penalty at the destination", c.name)
		}
	}
}

func TestEmptyFacilitiesCountAsUnknown(t *testing.T) {
	needs := Input{Needs: []string{"medical", "water"}}
	unknown := &candidate{shelter: region.Shelter{Type: "posko"}, avoids: true}
	known := &candidate{shelter: region.Shelter{Type: "posko", Facilities: []string{"power"}}, avoids: true}
	none := Evaluate(buildFeatures(unknown, outside, nil, Input{}))
	got := Evaluate(buildFeatures(unknown, outside, nil, needs))
	if got.Score != none.Score || !reflect.DeepEqual(got.Warnings, []string{"Fasilitas belum diketahui."}) || got.Reasons != nil {
		t.Fatalf("unknown facilities cost nothing: %+v vs %+v", got, none)
	}
	if without := Evaluate(buildFeatures(unknown, outside, nil, Input{})); without.Warnings != nil {
		t.Fatalf("no needs, no warning: %+v", without)
	}
	listed := Evaluate(buildFeatures(known, outside, nil, needs))
	if want := none.Score + MissingCriticalPenaltyMin + MissingNeedPenaltyMin; !near(listed.Score, want) ||
		!reflect.DeepEqual(listed.Warnings, []string{"Tidak tersedia: medical, water."}) {
		t.Fatalf("a known list still penalises: %+v want %v", listed, want)
	}
}

func TestAdviceValidatesNewParameters(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	ctx := context.Background()
	nan, neg, over := math.NaN(), -1.0, 360.5
	cases := []struct {
		name string
		in   Input
		want error
	}{
		{"negative people", Input{People: -1}, ErrBadPeople},
		{"too many people", Input{People: MaxPeople + 1}, ErrBadPeople},
		{"unknown need", Input{Needs: []string{"wifi"}}, ErrBadNeeds},
		{"empty need", Input{Needs: []string{""}}, ErrBadNeeds},
		{"negative heading", Input{Heading: &neg}, ErrBadHeading},
		{"heading above 360", Input{Heading: &over}, ErrBadHeading},
		{"NaN heading", Input{Heading: &nan}, ErrBadHeading},
	}
	for _, c := range cases {
		c.in.Origin, c.in.Mode, c.in.Limit = outside, "auto", 3
		if _, err := adv.Advise(ctx, slug, c.in); !errors.Is(err, c.want) {
			t.Errorf("%s: %v, want %v", c.name, err, c.want)
		}
	}
	h360, h0 := 360.0, 0.0
	for _, in := range []Input{{People: 1}, {People: MaxPeople}, {Heading: &h360}, {Heading: &h0}, {Needs: Needs}} {
		in.Origin, in.Mode, in.Limit = outside, "pedestrian", 3
		if _, err := adv.Advise(ctx, slug, in); err != nil {
			t.Errorf("%+v: %v", in, err)
		}
	}
}

func adviseWith(t *testing.T, adv *Advisor, in Input) *Advice {
	t.Helper()
	in.Origin, in.Mode, in.Limit = outside, "pedestrian", 3
	a, err := adv.Advise(context.Background(), slug, in)
	if err != nil {
		t.Fatal(err)
	}
	return a
}

func optionByID(t *testing.T, a *Advice, id string) Option {
	t.Helper()
	for _, o := range a.Options {
		if o.Destination.ID == id {
			return o
		}
	}
	t.Fatalf("%s is not among the options: %+v", id, a.Options)
	return Option{}
}

func TestAdviceWithoutNewParametersAddsNothing(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	a := adviseWith(t, adv, Input{})
	if len(a.Warnings) != 0 {
		t.Fatalf("advice warnings: %v", a.Warnings)
	}
	for _, o := range a.Options {
		text := strings.Join(append(slices.Clone(o.Reasons), o.Warnings...), " | ")
		for _, banned := range []string{"Muat untuk", "Fasilitas sesuai", "Tidak tersedia", "Kapasitas belum", "belakang arah", "mungkin tidak cukup"} {
			if strings.Contains(text, banned) {
				t.Fatalf("%s: unexpected %q in %q", o.Destination.ID, banned, text)
			}
		}
	}
	empty := adviseWith(t, adv, Input{Needs: []string{}})
	if !reflect.DeepEqual(a, empty) {
		t.Fatal("empty needs must equal no needs")
	}
}

func TestPoskoStaysFirstEvenWhenAccessibleIsNeeded(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	plain := adviseWith(t, adv, Input{})
	if plain.Options[0].Destination.ID != "shl-posko-1" {
		t.Fatalf("without needs the nearer posko wins: %+v", plain.Options[0].Destination)
	}
	a := adviseWith(t, adv, Input{Needs: []string{"accessible"}})
	if a.Options[0].Destination.ID != "shl-posko-1" {
		t.Fatalf("a posko is listed first even without wheelchair access: %+v", a.Options[0].Destination)
	}
	posko, barak := optionByID(t, a, "shl-posko-1"), optionByID(t, a, "shl-barak-1")
	if posko.DurationS >= barak.DurationS {
		t.Fatalf("the posko must be the nearer one: %d vs %d", posko.DurationS, barak.DurationS)
	}
	if !slices.Contains(posko.Warnings, "Tidak tersedia: accessible.") ||
		!slices.Contains(barak.Reasons, "Fasilitas sesuai kebutuhan: accessible.") || len(barak.Warnings) != 0 {
		t.Fatalf("posko %+v barak %+v", posko, barak)
	}
	before := optionByID(t, plain, "shl-posko-1").Score
	if math.Abs(posko.Score-before-MissingCriticalPenaltyMin) > 0.11 {
		t.Fatalf("posko score %v -> %v, want +%v", before, posko.Score, MissingCriticalPenaltyMin)
	}
	water := adviseWith(t, adv, Input{Needs: []string{"water", "WATER", "medical"}})
	posko = optionByID(t, water, "shl-posko-1")
	if !slices.Contains(posko.Warnings, "Tidak tersedia: water.") || !slices.Contains(posko.Reasons, "Fasilitas sesuai kebutuhan: medical.") {
		t.Fatalf("matching is case-insensitive and deduped: %+v", posko)
	}
	if math.Abs(posko.Score-before-MissingNeedPenaltyMin) > 0.11 {
		t.Fatalf("posko score %v -> %v, want +%v", before, posko.Score, MissingNeedPenaltyMin)
	}
}

func TestPeopleAddsCapacityPenalty(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	plain := adviseWith(t, adv, Input{})
	a := adviseWith(t, adv, Input{People: 100})
	posko := optionByID(t, a, "shl-posko-1")
	if !slices.Contains(posko.Warnings, "Kapasitas 50 orang mungkin tidak cukup untuk 100 orang.") {
		t.Fatalf("posko warnings: %v", posko.Warnings)
	}
	if want := optionByID(t, plain, "shl-posko-1").Score + 15; math.Abs(posko.Score-want) > 0.11 {
		t.Fatalf("posko score %v, want %v", posko.Score, want)
	}
	barak := optionByID(t, a, "shl-barak-1")
	if !slices.Contains(barak.Reasons, "Muat untuk 100 orang.") || len(barak.Warnings) != 0 {
		t.Fatalf("barak: %+v", barak)
	}
	if math.Abs(barak.Score-optionByID(t, plain, "shl-barak-1").Score) > 1e-9 {
		t.Fatal("enough capacity costs nothing")
	}
	exact := adviseWith(t, adv, Input{People: 50})
	if p := optionByID(t, exact, "shl-posko-1"); !slices.Contains(p.Reasons, "Muat untuk 50 orang.") || len(p.Warnings) != 0 {
		t.Fatalf("capacity equal to people fits: %+v", p)
	}
	if p := optionByID(t, adviseWith(t, adv, Input{People: 51}), "shl-posko-1"); len(p.Warnings) != 1 {
		t.Fatalf("one person more does not fit: %+v", p)
	}
}

func TestUnknownCapacityWarnsOnlyWhenPeopleIsGiven(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	pack, err := adv.sites.Pack(context.Background(), slug, "")
	if err != nil {
		t.Fatal(err)
	}
	var unknown *candidate
	for _, s := range pack.Shelters {
		if s.ID == "shl-posko-1" {
			s.Capacity = 0
			unknown = &candidate{shelter: s, avoids: true}
		}
	}
	with := Evaluate(buildFeatures(unknown, outside, nil, Input{People: 20}))
	without := Evaluate(buildFeatures(unknown, outside, nil, Input{}))
	if !slices.Contains(with.Warnings, "Kapasitas belum diketahui.") || without.Warnings != nil || with.Score != without.Score {
		t.Fatalf("with %+v without %+v", with, without)
	}
}

func TestHeadingAwayFromPoskoCostsMinutes(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	plain := adviseWith(t, adv, Input{})
	posko := optionByID(t, plain, "shl-posko-1")
	bearing := bearingDeg(outside, Point{Lat: posko.Destination.Lat, Lng: posko.Destination.Lng})
	if bearing < 200 || bearing > 250 {
		t.Fatalf("setup: the posko lies south-west, got %v", bearing)
	}
	toward, away := bearing, math.Mod(bearing+180, 360)
	a := adviseWith(t, adv, Input{Heading: &toward})
	if p := optionByID(t, a, "shl-posko-1"); p.Score != posko.Score || len(p.Warnings) != 0 {
		t.Fatalf("heading towards the posko is free: %+v", p)
	}
	b := adviseWith(t, adv, Input{Heading: &away})
	p := optionByID(t, b, "shl-posko-1")
	if !slices.Contains(p.Warnings, "Tujuan ada di belakang arah jalanmu.") || math.Abs(p.Score-posko.Score-HeadingMaxPenaltyMin) > 0.11 {
		t.Fatalf("heading away: %+v vs %v", p, posko.Score)
	}
	zero, full := 0.0, 360.0
	z, f := adviseWith(t, adv, Input{Heading: &zero}), adviseWith(t, adv, Input{Heading: &full})
	if !reflect.DeepEqual(z, f) {
		t.Fatal("heading 0 and 360 are the same course")
	}
}

func newAdvisorWithZone(t *testing.T, ring Ring) *Advisor {
	t.Helper()
	dir := t.TempDir()
	src := filepath.Join("..", "..", "data", "regions", slug)
	dst := filepath.Join(dir, "regions", slug)
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(src)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		b, err := os.ReadFile(filepath.Join(src, e.Name()))
		if err != nil {
			t.Fatal(err)
		}
		if e.Name() == "hazard_zones.geojson" {
			var coords strings.Builder
			for i, p := range ring {
				if i > 0 {
					coords.WriteString(",")
				}
				coords.WriteString("[" + strconv.FormatFloat(p[0], 'f', -1, 64) + "," + strconv.FormatFloat(p[1], 'f', -1, 64) + "]")
			}
			b = []byte(`{"type":"FeatureCollection","features":[{"type":"Feature","properties":{"id":"hz-test","name":"Uji","kind":"krb3","hazard_type":"volcano","notes":"uji"},"geometry":{"type":"Polygon","coordinates":[[` + coords.String() + `]]}}]}`)
		}
		if err := os.WriteFile(filepath.Join(dst, e.Name()), b, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	regions, err := region.Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "z.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return NewAdvisor(community.NewStore(db, regions), closures.NewStore(db, regions), NewClient(newFake(t).srv.URL))
}

func TestAdviceWarnsWhenTheCourseLeadsIntoADangerZone(t *testing.T) {
	adv := newAdvisorWithZone(t, squareAround(-7.585, 110.42, 0.005))
	origin := Point{Lat: -7.61, Lng: 110.42}
	north, south, side := 0.0, 180.0, 90.0
	advise := func(h *float64) *Advice {
		a, err := adv.Advise(context.Background(), slug, Input{Origin: origin, Mode: "pedestrian", Limit: 3, Heading: h})
		if err != nil {
			t.Fatal(err)
		}
		return a
	}
	if a := advise(&north); len(a.Warnings) != 1 || a.Warnings[0] != "Arah jalanmu menuju zona bahaya, sekitar 2.2 km di depan." {
		t.Fatalf("heading into the zone: %v", a.Warnings)
	}
	for name, h := range map[string]*float64{"away": &south, "sideways": &side, "no heading": nil} {
		if a := advise(h); len(a.Warnings) != 0 {
			t.Fatalf("%s: %v", name, a.Warnings)
		}
	}
}

func TestNoDangerAheadWarningWhenAlreadyInsideAZone(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	inside := Point{Lat: -7.56, Lng: 110.446}
	north := 0.0
	a, err := adv.Advise(context.Background(), slug, Input{Origin: inside, Mode: "auto", Limit: 2, Heading: &north})
	if err != nil {
		t.Fatal(err)
	}
	if len(a.Warnings) != 1 || !strings.Contains(a.Warnings[0], "Posisimu berada di dalam zona bahaya") {
		t.Fatalf("only the existing warning is shown: %v", a.Warnings)
	}
}

func TestAdviceWarnsBeforeALargeZoneFromItsEdge(t *testing.T) {
	adv := newAdvisorWithZone(t, Ring{{110.397, -7.587}, {110.495, -7.587}, {110.495, -7.495}, {110.397, -7.495}, {110.397, -7.587}})
	origin := Point{Lat: -7.597, Lng: 110.446}
	north, south := 0.0, 180.0
	advise := func(h *float64) *Advice {
		a, err := adv.Advise(context.Background(), slug, Input{Origin: origin, Mode: "pedestrian", Limit: 3, Heading: h})
		if err != nil {
			t.Fatal(err)
		}
		return a
	}
	if a := advise(&north); len(a.Warnings) != 1 || !strings.HasPrefix(a.Warnings[0], "Arah jalanmu menuju zona bahaya, sekitar 1.1 km di depan") {
		t.Fatalf("heading at the zone: %v", a.Warnings)
	}
	if a := advise(&south); len(a.Warnings) != 0 {
		t.Fatalf("heading away: %v", a.Warnings)
	}
}
