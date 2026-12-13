package routing

import (
	"context"
	"encoding/json"
	"slices"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

func TestAdviceOutsideThePackAvoidsLiveVolcanoZones(t *testing.T) {
	adv, fake, _ := newAdvisor(t)
	adv.Zones = func(context.Context) []region.HazardZone {
		return []region.HazardZone{{ID: "magma-X", Kind: "krb3", HazardType: "volcano", Name: "Gunung X", Geometry: json.RawMessage(`{"type":"Polygon","coordinates":[[[112.90,-8.14],[112.94,-8.14],[112.94,-8.10],[112.90,-8.10],[112.90,-8.14]]]}`)}}
	}
	advice, err := adv.Advise(context.Background(), slug, Input{Origin: Point{Lat: -8.20, Lng: 112.92}, Mode: "auto", Target: &Point{Lat: -8.30, Lng: 112.92}, TargetName: "Lapangan"})
	if err != nil {
		t.Fatal(err)
	}
	if len(advice.Options) != 1 || advice.Options[0].Destination.ID != TargetID || advice.Options[0].Destination.Name != "Lapangan" {
		t.Fatalf("options = %+v", advice.Options)
	}
	if advice.SuggestPosko != nil || !slices.Contains(advice.Warnings, outsideWarning) {
		t.Fatalf("suggest = %v, warnings = %v", advice.SuggestPosko, advice.Warnings)
	}
	if len(fake.routeRings) == 0 || fake.routeRings[0] == 0 {
		t.Fatalf("zone not excluded: %v", fake.routeRings)
	}
}

func TestAdviceOutsideIndonesiaIsRejected(t *testing.T) {
	adv, _, _ := newAdvisor(t)
	for _, in := range []Input{
		{Origin: Point{Lat: 35.6, Lng: 139.7}, Mode: "auto"},
		{Origin: Point{Lat: -6.2, Lng: 106.8}, Mode: "auto", Target: &Point{Lat: 35.6, Lng: 139.7}},
	} {
		if _, err := adv.Advise(context.Background(), slug, in); err != ErrOutOfRegion {
			t.Fatalf("err = %v for %+v", err, in)
		}
	}
}
