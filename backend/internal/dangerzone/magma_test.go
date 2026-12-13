package dangerzone

import (
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/magma"
)

func TestOnlyDangerousVolcanoesWithARadius(t *testing.T) {
	lat, lng, radius, zero := -8.1, 112.9, 13.0, 0.0
	zones := FromVolcanoes([]magma.VolcanoLevel{
		{Code: "SMR", Name: "Semeru", Level: 3, Lat: &lat, Lng: &lng, DangerRadiusKm: &radius},
		{Code: "NRM", Name: "Normal", Level: 1, Lat: &lat, Lng: &lng, DangerRadiusKm: &radius},
		{Code: "NOR", Name: "Tanpa radius", Level: 4, Lat: &lat, Lng: &lng},
		{Code: "ZER", Name: "Nol", Level: 2, Lat: &lat, Lng: &lng, DangerRadiusKm: &zero},
	})
	if len(zones) != 1 || zones[0].ID != "magma-SMR" || zones[0].Name != "Gunung Semeru Level 3, radius 13 km" {
		t.Fatalf("%+v", zones)
	}
	rings := hazard.Rings(zones, hazard.RouteKinds)
	if len(rings) != 1 || !hazard.InAny(rings, lat+0.1, lng) || hazard.InAny(rings, lat+0.13, lng) {
		t.Fatal("circle does not match the radius")
	}
	if len(Near(zones, lat, lng+0.2, 20)) != 1 || len(Near(zones, -6.2, 106.8, 100)) != 0 {
		t.Fatal("near filter")
	}
}
