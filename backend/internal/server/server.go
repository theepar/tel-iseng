// Package server wires all HTTP routes.
package server

import (
	"database/sql"
	"errors"
	"log/slog"
	"math"
	"net/http"
	"os"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

type Deps struct {
	DB            *sql.DB
	Log           *slog.Logger
	Regions       *region.Store
	Auth          *auth.Auth
	Groups        *groups.Service
	Magma         *magma.Aggregator // nil when MAGMA is not configured
	Alerts        *alerts.Store
	VolunteerPins map[string]string
	TrustProxy    bool
	Version       string
}

type server struct {
	Deps
	ipLimit  *ratelimit.Limiter
	pinLimit *ratelimit.Limiter
}

var volcanoCodeRe = regexp.MustCompile(`^[A-Z]{3}$`)

// New returns the root handler.
func New(d Deps) http.Handler {
	s := &server{
		Deps:     d,
		ipLimit:  ratelimit.New(240, time.Minute),
		pinLimit: ratelimit.New(5, time.Minute),
	}
	mux := http.NewServeMux()

	mux.HandleFunc("GET /healthz", s.health)

	// Public, read-only.
	mux.HandleFunc("GET /api/regions", s.regions)
	mux.HandleFunc("GET /api/pack/{slug}", s.pack)
	mux.HandleFunc("GET /tiles/{file}", s.tiles)
	mux.HandleFunc("GET /api/magma/status", s.magmaStatus)
	mux.HandleFunc("GET /api/magma/var/{code}", s.magmaVar)
	mux.HandleFunc("GET /api/alerts", s.alertList)
	mux.HandleFunc("GET /api/alerts/public-key", s.alertKey)
	mux.HandleFunc("POST /api/volunteer/verify", s.volunteerVerify)

	// Device identity.
	mux.HandleFunc("POST /api/devices/register", d.Auth.Register)

	// Groups (signed requests only).
	gh := &groups.Handlers{
		Svc:        d.Groups,
		Log:        d.Log,
		JoinLimit:  ratelimit.New(10, time.Minute),
		JoinIPLim:  ratelimit.New(30, time.Minute),
		TrustProxy: d.TrustProxy,
	}
	gh.Register(mux, d.Auth.Require)

	return httpx.Middleware(d.Log, s.limitByIP(mux))
}

func (s *server) limitByIP(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Tiles are big, resumable downloads with many range requests.
		if !strings.HasPrefix(r.URL.Path, "/tiles/") {
			if ok, retry := s.ipLimit.Allow(httpx.ClientIP(r, s.TrustProxy)); !ok {
				w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
				httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

func (s *server) health(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"version": s.Version,
		"magma":   s.Magma != nil,
	})
}

type regionItem struct {
	*region.Region
	DistanceKm *float64 `json:"distance_km,omitempty"`
	Contains   bool     `json:"contains,omitempty"`
}

// regions lists published regions. With ?lat&lng, regions containing the
// point come first, then by distance to the region center.
func (s *server) regions(w http.ResponseWriter, r *http.Request) {
	list := s.Regions.Regions()
	items := make([]regionItem, len(list))
	for i, reg := range list {
		items[i] = regionItem{Region: reg}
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
	httpx.JSON(w, http.StatusOK, map[string]any{"regions": items})
}

func (s *server) pack(w http.ResponseWriter, r *http.Request) {
	p := s.Regions.Since(r.PathValue("slug"), r.URL.Query().Get("since"))
	if p == nil {
		httpx.Error(w, http.StatusNotFound, "region_not_found", "")
		return
	}
	httpx.JSON(w, http.StatusOK, p)
}

// tiles serves <slug>.mbtiles with Range support so downloads can resume.
func (s *server) tiles(w http.ResponseWriter, r *http.Request) {
	slug, ok := strings.CutSuffix(r.PathValue("file"), ".mbtiles")
	if !ok || !s.Regions.HasTiles(slug) {
		httpx.Error(w, http.StatusNotFound, "tiles_not_found", "")
		return
	}
	f, err := os.Open(s.Regions.TilesPath(slug))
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
	w.Header().Set("Content-Type", "application/vnd.sqlite3")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	http.ServeContent(w, r, slug+".mbtiles", fi.ModTime(), f)
}

func (s *server) magmaStatus(w http.ResponseWriter, r *http.Request) {
	if s.Magma == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	st, err := s.Magma.Status(r.Context())
	if err != nil {
		s.Log.Warn("magma status", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, st)
}

func (s *server) magmaVar(w http.ResponseWriter, r *http.Request) {
	code := strings.ToUpper(r.PathValue("code"))
	if !volcanoCodeRe.MatchString(code) {
		httpx.Error(w, http.StatusBadRequest, "bad_code", "")
		return
	}
	if s.Magma == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	rep, err := s.Magma.Var(r.Context(), code)
	if err != nil {
		s.Log.Warn("magma var", "code", code, "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, rep)
}

func (s *server) alertList(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	list, err := s.Alerts.List(r.Context(), after)
	if err != nil {
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"alerts": list})
}

func (s *server) alertKey(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, map[string]string{"alg": "ed25519", "public_key": s.Alerts.PublicKey()})
}

func (s *server) volunteerVerify(w http.ResponseWriter, r *http.Request) {
	if ok, retry := s.pinLimit.Allow(httpx.ClientIP(r, s.TrustProxy)); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
		httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
		return
	}
	var req struct {
		Slug string `json:"slug"`
		PIN  string `json:"pin"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		var mbe *http.MaxBytesError
		if errors.As(err, &mbe) {
			httpx.Error(w, http.StatusRequestEntityTooLarge, "too_large", "")
			return
		}
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	hash, ok := s.VolunteerPins[req.Slug]
	valid := ok && req.PIN != "" && auth.VerifyPIN(hash, req.PIN)
	httpx.JSON(w, http.StatusOK, map[string]bool{"ok": valid})
}
