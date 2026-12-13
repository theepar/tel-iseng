package controllers

import (
	"context"
	"errors"
	"log/slog"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/routing"
)

type Routes struct {
	Advisor    *routing.Advisor
	Log        *slog.Logger
	IPLimit    *ratelimit.Limiter
	TrustProxy httpx.Proxies
}

func (c Routes) Advice(w http.ResponseWriter, r *http.Request) {
	if c.Advisor == nil {
		httpx.Error(w, http.StatusServiceUnavailable, routing.ErrUnavailable.Error(), "")
		return
	}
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
	mode := q.Get("mode")
	if mode == "" {
		mode = "auto"
	}
	if !routing.ValidMode(mode) {
		httpx.Error(w, http.StatusBadRequest, routing.ErrBadMode.Error(), "")
		return
	}
	limit := routing.DefaultLimit
	if raw := q.Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > routing.MaxLimit {
			httpx.Error(w, http.StatusBadRequest, "bad_limit", "")
			return
		}
		limit = n
	}
	people := 0
	if raw := q.Get("people"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > routing.MaxPeople {
			httpx.Error(w, http.StatusBadRequest, routing.ErrBadPeople.Error(), "")
			return
		}
		people = n
	}
	var needs []string
	if q.Has("needs") {
		list, err := routing.ParseNeeds(q.Get("needs"))
		if err != nil {
			httpx.Error(w, http.StatusBadRequest, routing.ErrBadNeeds.Error(), "")
			return
		}
		needs = list
	}
	var heading *float64
	if raw := q.Get("heading"); raw != "" {
		deg, err := strconv.ParseFloat(raw, 64)
		norm, ok := routing.NormalizeHeading(deg)
		if err != nil || !ok {
			httpx.Error(w, http.StatusBadRequest, routing.ErrBadHeading.Error(), "")
			return
		}
		heading = &norm
	}
	var target *routing.Point
	if raw := q.Get("to"); raw != "" {
		a, b, ok := strings.Cut(raw, ",")
		toLat, errA := strconv.ParseFloat(a, 64)
		toLng, errB := strconv.ParseFloat(b, 64)
		if !ok || errA != nil || errB != nil || math.Abs(toLat) > 90 || math.Abs(toLng) > 180 || math.IsNaN(toLat+toLng) {
			httpx.Error(w, http.StatusBadRequest, "bad_location", "")
			return
		}
		target = &routing.Point{Lat: toLat, Lng: toLng}
	}
	name := []rune(q.Get("name"))
	if len(name) > 100 {
		name = name[:100]
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	advice, err := c.Advisor.Advise(ctx, r.PathValue("slug"), routing.Input{
		Origin: routing.Point{Lat: lat, Lng: lng}, Mode: mode, Limit: limit,
		People: people, Needs: needs, Heading: heading,
		Target: target, TargetName: string(name),
	})
	switch {
	case errors.Is(err, routing.ErrRegionNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, routing.ErrOutOfRegion):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, routing.ErrBusy):
		w.Header().Set("Retry-After", "2")
		httpx.Error(w, http.StatusServiceUnavailable, err.Error(), "")
	case errors.Is(err, routing.ErrUnavailable):
		c.Log.Warn("route advice upstream", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, routing.ErrUnavailable.Error(), "")
	case err != nil:
		c.Log.Error("route advice", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	default:
		w.Header().Set("Cache-Control", "no-store")
		httpx.JSON(w, http.StatusOK, advice)
	}
}
