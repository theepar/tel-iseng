package region

import (
	"fmt"
	"math"
	"os"
)

const BasemapSlug = "indonesia"

type Basemap struct {
	Slug           string     `json:"slug"`
	Name           string     `json:"name"`
	BBox           [4]float64 `json:"bbox"`
	TilesURL       string     `json:"tiles_url"`
	TilesSizeMB    float64    `json:"tiles_size_mb"`
	TilesSizeBytes int64      `json:"tiles_size_bytes"`
	TilesVersion   string     `json:"tiles_version"`
}

func (s *Store) Basemap() *Basemap {
	fi, err := os.Stat(s.TilesPath(BasemapSlug))
	if err != nil || fi.IsDir() || fi.Size() <= 0 {
		return nil
	}
	return &Basemap{
		Slug:           BasemapSlug,
		Name:           "Peta dasar Indonesia",
		BBox:           [4]float64{94.5, -11.5, 141.5, 6.5},
		TilesURL:       "/tiles/" + BasemapSlug + ".mbtiles",
		TilesSizeMB:    math.Round(float64(fi.Size())/(1<<20)*10) / 10,
		TilesSizeBytes: fi.Size(),
		TilesVersion:   fmt.Sprintf("%d-%d", fi.Size(), fi.ModTime().UnixNano()),
	}
}
