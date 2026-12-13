package dangerzone

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	MinLevel = 2
	Kind     = "krb3"
	segments = 36
)

type Source func(context.Context) []region.HazardZone

func FromMagma(a *magma.Aggregator) Source {
	return func(ctx context.Context) []region.HazardZone {
		if a == nil {
			return nil
		}
		data, err := a.Map(ctx)
		if err != nil {
			return nil
		}
		return FromVolcanoes(data.Volcanoes)
	}
}

func FromVolcanoes(volcanoes []magma.VolcanoLevel) []region.HazardZone {
	var out []region.HazardZone
	for _, v := range volcanoes {
		if v.Level < MinLevel || v.Lat == nil || v.Lng == nil || v.DangerRadiusKm == nil || *v.DangerRadiusKm <= 0 {
			continue
		}
		ring := circle(*v.Lat, *v.Lng, *v.DangerRadiusKm)
		geometry, err := json.Marshal(map[string]any{"type": "Polygon", "coordinates": [][][2]float64{ring}})
		if err != nil {
			continue
		}
		out = append(out, region.HazardZone{
			ID:   "magma-" + v.Code,
			Name: fmt.Sprintf("Gunung %s Level %d, radius %s km", v.Name, v.Level, strconv.FormatFloat(*v.DangerRadiusKm, 'f', -1, 64)),
			Kind: Kind, HazardType: "volcano", Geometry: geometry,
		})
	}
	return out
}

func circle(lat, lng, radiusKm float64) [][2]float64 {
	ring := make([][2]float64, 0, segments+1)
	for i := range segments {
		theta := 2 * math.Pi * float64(i) / segments
		ring = append(ring, [2]float64{
			lng + radiusKm*math.Sin(theta)/(111.32*math.Cos(lat*math.Pi/180)),
			lat + radiusKm*math.Cos(theta)/111.32,
		})
	}
	return append(ring, ring[0])
}

func Near(zones []region.HazardZone, lat, lng, withinKm float64) []region.HazardZone {
	var out []region.HazardZone
	for _, z := range zones {
		var g struct {
			Coordinates json.RawMessage `json:"coordinates"`
		}
		if json.Unmarshal(z.Geometry, &g) != nil {
			continue
		}
		if closest(g.Coordinates, lat, lng) <= withinKm*1000 {
			out = append(out, z)
		}
	}
	return out
}

func closest(raw json.RawMessage, lat, lng float64) float64 {
	var pair []float64
	if json.Unmarshal(raw, &pair) == nil && len(pair) >= 2 {
		return geo.Haversine(lat, lng, pair[1], pair[0])
	}
	var parts []json.RawMessage
	best := math.Inf(1)
	if json.Unmarshal(raw, &parts) == nil {
		for _, p := range parts {
			best = min(best, closest(p, lat, lng))
		}
	}
	return best
}
