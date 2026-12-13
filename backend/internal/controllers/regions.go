package controllers

import (
	"errors"
	"log/slog"
	"math"
	"net/http"
	"os"
	"slices"
	"strconv"
	"strings"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

type Regions struct {
	Store *region.Store
	Sites *community.Store
	Log   *slog.Logger
}

type regionItem struct {
	*region.Region
	DistanceKm *float64 `json:"distance_km,omitempty"`
	Contains   bool     `json:"contains,omitempty"`
}

func (c Regions) Index(w http.ResponseWriter, r *http.Request) {
	list := c.Store.Regions()
	items := make([]regionItem, len(list))
	for i, reg := range list {
		pack, err := c.Sites.Pack(r.Context(), reg.Slug, "")
		if err != nil {
			writeCommunityError(w, c.Log, err)
			return
		}
		items[i] = regionItem{Region: pack.Region}
	}

	q := r.URL.Query()
	lat, errLat := strconv.ParseFloat(q.Get("lat"), 64)
	lng, errLng := strconv.ParseFloat(q.Get("lng"), 64)
	if errLat == nil && errLng == nil && math.Abs(lat) <= 90 && math.Abs(lng) <= 180 {
		for i := range items {
			reg := items[i].Region
			d := math.Round(geo.Haversine(lat, lng, reg.Center[1], reg.Center[0])/100) / 10
			items[i].DistanceKm = &d
			items[i].Contains = geo.InBBox(reg.BBox, lat, lng)
		}
		slices.SortStableFunc(items, func(a, b regionItem) int {
			if a.Contains != b.Contains {
				if a.Contains {
					return -1
				}
				return 1
			}
			switch {
			case *a.DistanceKm < *b.DistanceKm:
				return -1
			case *a.DistanceKm > *b.DistanceKm:
				return 1
			}
			return 0
		})
	}
	out := map[string]any{"regions": items}
	if bm := c.Store.Basemap(); bm != nil {
		out["basemap"] = bm
	}
	httpx.JSON(w, http.StatusOK, out)
}

func (c Regions) Pack(w http.ResponseWriter, r *http.Request) {
	p, err := c.Sites.Pack(r.Context(), r.PathValue("slug"), r.URL.Query().Get("since"))
	if errors.Is(err, community.ErrNotFound) {
		httpx.Error(w, http.StatusNotFound, "region_not_found", "")
		return
	}
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	w.Header().Set("Cache-Control", "no-cache")
	if p.Region != nil {

		etag := `"` + p.DataVersion + `"`
		w.Header().Set("ETag", etag)
		if etagMatches(r.Header.Get("If-None-Match"), etag) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
	}
	httpx.JSON(w, http.StatusOK, p)
}

func etagMatches(header, etag string) bool {
	for _, candidate := range strings.Split(header, ",") {
		candidate = strings.TrimPrefix(strings.TrimSpace(candidate), "W/")
		if candidate == "*" || candidate == etag {
			return true
		}
	}
	return false
}

func (c Regions) Tiles(w http.ResponseWriter, r *http.Request) {
	slug, ok := strings.CutSuffix(r.PathValue("file"), ".mbtiles")
	if !ok || !c.Store.HasTiles(slug) {
		httpx.Error(w, http.StatusNotFound, "tiles_not_found", "")
		return
	}
	f, err := os.Open(c.Store.TilesPath(slug))
	if err != nil {
		httpx.Error(w, http.StatusNotFound, "tiles_not_found", "")
		return
	}
	defer f.Close()
	fi, err := f.Stat()
	if err != nil {
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}
	if strings.HasPrefix(slug, "vector-") {
		version := region.VectorVersion(fi)
		if requested := r.URL.Query().Get("v"); requested != "" && requested != version {
			httpx.Error(w, http.StatusNotFound, "vector_version_changed", "")
			return
		}
		w.Header().Set("ETag", `"`+version+`"`)
	}
	w.Header().Set("Content-Type", "application/vnd.sqlite3")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	http.ServeContent(w, r, slug+".mbtiles", fi.ModTime(), f)
}
