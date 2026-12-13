package national

import (
	"compress/gzip"
	"encoding/json"
	"errors"
	"io/fs"
	"math"
	"os"
	"sort"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	cellSize    = 0.1
	Description = "Titik kumpul usulan dari data OpenStreetMap, belum diverifikasi."
)

var kinds = map[string]struct {
	label  string
	weight float64
}{
	"assembly_point":   {"Titik kumpul", 0.5},
	"stadium":          {"Stadion", 0.8},
	"park":             {"Taman", 0.8},
	"pitch":            {"Lapangan", 0.8},
	"townhall":         {"Kantor pemerintahan", 1},
	"community_centre": {"Balai warga", 1},
	"school":           {"Sekolah", 1.2},
}

type point struct {
	lat, lng       float64
	kind, name, id string
}

type Index struct {
	source string
	cells  map[[2]int][]point
	size   int
}

func cell(lat, lng float64) [2]int {
	return [2]int{int(math.Floor(lat / cellSize)), int(math.Floor(lng / cellSize))}
}

func Load(path string) (*Index, error) {
	f, err := os.Open(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	z, err := gzip.NewReader(f)
	if err != nil {
		return nil, err
	}
	var doc struct {
		Source string  `json:"source"`
		Points [][]any `json:"points"`
	}
	if err := json.NewDecoder(z).Decode(&doc); err != nil {
		return nil, err
	}
	index := &Index{source: doc.Source, cells: map[[2]int][]point{}}
	for _, row := range doc.Points {
		if len(row) != 5 {
			return nil, errors.New("bad evacuation point row")
		}
		lat, okLat := row[0].(float64)
		lng, okLng := row[1].(float64)
		kind, _ := row[2].(string)
		name, _ := row[3].(string)
		id, _ := row[4].(string)
		if !okLat || !okLng || !geo.InIndonesia(lat, lng) || kinds[kind].label == "" || id == "" {
			return nil, errors.New("bad evacuation point")
		}
		if name == "" {
			name = kinds[kind].label
		}
		key := cell(lat, lng)
		index.cells[key] = append(index.cells[key], point{lat, lng, kind, name, id})
		index.size++
	}
	return index, nil
}

func (i *Index) Len() int {
	if i == nil {
		return 0
	}
	return i.size
}

func (i *Index) Near(lat, lng, radiusKm float64, limit int) []region.Shelter {
	out := []region.Shelter{}
	if i == nil || limit <= 0 || !geo.InIndonesia(lat, lng) {
		return out
	}
	span := int(math.Ceil(radiusKm/(111.32*cellSize))) + 1
	center := cell(lat, lng)
	type hit struct {
		p     point
		score float64
	}
	var hits []hit
	for y := center[0] - span; y <= center[0]+span; y++ {
		for x := center[1] - span; x <= center[1]+span; x++ {
			for _, p := range i.cells[[2]int{y, x}] {
				d := geo.Haversine(lat, lng, p.lat, p.lng)
				if d <= radiusKm*1000 {
					hits = append(hits, hit{p, d * kinds[p.kind].weight})
				}
			}
		}
	}
	sort.Slice(hits, func(a, b int) bool {
		if hits[a].score != hits[b].score {
			return hits[a].score < hits[b].score
		}
		return hits[a].p.id < hits[b].p.id
	})
	for _, h := range hits[:min(limit, len(hits))] {
		out = append(out, region.Shelter{
			ID: "osm-" + h.p.id, Name: h.p.name, Type: "assembly_point",
			Lat: h.p.lat, Lng: h.p.lng, Facilities: []string{}, Active: true,
			Source: i.source, Description: Description,
		})
	}
	return out
}
