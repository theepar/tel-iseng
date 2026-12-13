package controllers

import (
	"math"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/national"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	pointRadiusKm    = 15.0
	pointMaxRadiusKm = 50.0
	pointLimit       = 60
	pointMaxLimit    = 200
)

type Points struct {
	Index      *national.Index
	IPLimit    *ratelimit.Limiter
	TrustProxy httpx.Proxies
}

func (c Points) Near(w http.ResponseWriter, r *http.Request) {
	if !allowLimits(w, r, c.TrustProxy, nil, c.IPLimit, "") {
		return
	}
	q := r.URL.Query()
	lat, errLat := strconv.ParseFloat(q.Get("lat"), 64)
	lng, errLng := strconv.ParseFloat(q.Get("lng"), 64)
	if errLat != nil || errLng != nil || math.Abs(lat) > 90 || math.Abs(lng) > 180 || math.IsNaN(lat+lng) {
		httpx.Error(w, http.StatusBadRequest, "bad_location", "")
		return
	}
	radius := pointRadiusKm
	if raw := q.Get("radius_km"); raw != "" {
		n, err := strconv.ParseFloat(raw, 64)
		if err != nil || !(n > 0 && n <= pointMaxRadiusKm) {
			httpx.Error(w, http.StatusBadRequest, "bad_radius", "")
			return
		}
		radius = n
	}
	limit := pointLimit
	if raw := q.Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > pointMaxLimit {
			httpx.Error(w, http.StatusBadRequest, "bad_limit", "")
			return
		}
		limit = n
	}
	w.Header().Set("Cache-Control", "public, max-age=3600")
	httpx.JSON(w, http.StatusOK, map[string][]region.Shelter{"items": c.Index.Near(lat, lng, radius, limit)})
}
