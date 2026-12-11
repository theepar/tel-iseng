package hazard

import (
	"encoding/json"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

type Ring [][2]float64

var (
	RouteKinds = map[string]bool{"krb3": true, "lahar": true, "landslide": true, "tsunami": true}
	PoskoKinds = map[string]bool{"krb3": true, "krb2": true, "lahar": true, "landslide": true, "tsunami": true}
)

const closureHalfSide = 0.0004

func ExteriorRings(raw json.RawMessage) []Ring {
	var g struct {
		Type        string          `json:"type"`
		Coordinates json.RawMessage `json:"coordinates"`
	}
	if json.Unmarshal(raw, &g) != nil {
		return nil
	}
	var out []Ring
	switch g.Type {
	case "Polygon":
		var poly [][][2]float64
		if json.Unmarshal(g.Coordinates, &poly) == nil && len(poly) > 0 {
			out = append(out, Ring(poly[0]))
		}
	case "MultiPolygon":
		var multi [][][][2]float64
		if json.Unmarshal(g.Coordinates, &multi) == nil {
			for _, poly := range multi {
				if len(poly) > 0 {
					out = append(out, Ring(poly[0]))
				}
			}
		}
	}
	return out
}

func Rings(zones []region.HazardZone, kinds map[string]bool) []Ring {
	var out []Ring
	for _, z := range zones {
		if !kinds[z.Kind] {
			continue
		}
		for _, r := range ExteriorRings(z.Geometry) {
			if len(r) >= 4 {
				out = append(out, r)
			}
		}
	}
	return out
}

func ClosureRing(lat, lng float64) Ring {
	d := closureHalfSide
	return Ring{{lng - d, lat - d}, {lng + d, lat - d}, {lng + d, lat + d}, {lng - d, lat + d}, {lng - d, lat - d}}
}

func InRing(r Ring, lat, lng float64) bool {
	in := false
	for i, j := 0, len(r)-1; i < len(r); j, i = i, i+1 {
		xi, yi, xj, yj := r[i][0], r[i][1], r[j][0], r[j][1]
		if (yi > lat) != (yj > lat) && lng < (xj-xi)*(lat-yi)/(yj-yi)+xi {
			in = !in
		}
	}
	return in
}

func InAny(rs []Ring, lat, lng float64) bool {
	for _, r := range rs {
		if InRing(r, lat, lng) {
			return true
		}
	}
	return false
}

type Hit struct {
	Kind string `json:"kind"`
	Name string `json:"name,omitempty"`
}

func Check(zones []region.HazardZone, kinds map[string]bool, lat, lng float64) []Hit {
	var hits []Hit
	for _, z := range zones {
		if !kinds[z.Kind] {
			continue
		}
		for _, r := range ExteriorRings(z.Geometry) {
			if len(r) >= 4 && InRing(r, lat, lng) {
				hits = append(hits, Hit{Kind: z.Kind, Name: z.Name})
				break
			}
		}
	}
	return hits
}
