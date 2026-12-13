package routes

import (
	"context"
	"database/sql"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/account"
	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/controllers"
	"github.com/theepar/tel-iseng/backend/internal/dangerzone"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/national"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/routing"
)

const (
	RegisterPerIPPerHour      = 1000
	SignedPerDevicePerMinute  = 120
	FloodPerIPPerMinute       = 6000
	RouteAdvicePerIPPerMinute = 600
)

func isCriticalRead(r *http.Request) bool {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		return false
	}
	path := r.URL.Path
	switch {
	case path == "/healthz", path == "/api/regions", path == "/api/magma/status", path == "/api/alerts":
		return true
	case strings.HasPrefix(path, "/tiles/"), strings.HasPrefix(path, "/api/pack/"), strings.HasPrefix(path, "/api/alerts/"):
		return true
	case strings.HasPrefix(path, "/api/regions/"):
		return strings.HasSuffix(path, "/sync") || strings.HasSuffix(path, "/hazard-check")
	}
	return false
}

type Deps struct {
	DB                  *sql.DB
	Log                 *slog.Logger
	Regions             *region.Store
	Auth                *auth.Auth
	Forum               *forum.Store
	Route               *routing.Advisor
	SocketPing          time.Duration
	Magma               *magma.Aggregator
	MagmaAllowedDevices map[string]struct{}
	Alerts              *alerts.Store
	TrustProxy          httpx.Proxies
	SocketsPerIP        int
	Version             string
	Points              *national.Index
}

func New(d Deps) http.Handler {
	sites := community.NewStore(d.DB, d.Regions)
	zones := dangerzone.FromMagma(d.Magma)
	sites.Zones = zones
	if d.Route != nil {
		d.Route.Zones = zones
		d.Route.Points = d.Points
	}
	pointsAPI := controllers.Points{Index: d.Points, TrustProxy: d.TrustProxy, IPLimit: ratelimit.New(RouteAdvicePerIPPerMinute, time.Minute)}
	regions := controllers.Regions{Store: d.Regions, Sites: sites, Log: d.Log}
	vector := controllers.NewVectorMaps(d.Regions, d.Log)
	magmaAPI := controllers.Magma{Service: d.Magma, Log: d.Log}
	alertAPI := controllers.Alerts{Store: d.Alerts}
	closureStore := closures.NewStore(d.DB, d.Regions)
	closureAPI := controllers.Closures{
		Store: closureStore, Log: d.Log, TrustProxy: d.TrustProxy,
		DeviceLimit: ratelimit.New(20, time.Hour), IPLimit: ratelimit.New(1000, time.Hour),
	}
	if d.Forum == nil {
		d.Forum = forum.NewStore(d.DB, d.Regions, PoskoSource(sites))
	}
	forumAPI := controllers.Forums{
		Store: d.Forum, Log: d.Log, TrustProxy: d.TrustProxy,
		PostDeviceLimit: ratelimit.New(20, time.Minute), PostIPLimit: ratelimit.New(2000, time.Minute),
		ConnectLimit: ratelimit.New(2000, time.Minute), Sockets: &controllers.SocketGuard{Max: d.SocketsPerIP},
		PingEvery: d.SocketPing, PresenceLimit: ratelimit.New(20, time.Minute),
	}
	routeAPI := controllers.Routes{
		Advisor: d.Route, Log: d.Log, TrustProxy: d.TrustProxy, IPLimit: ratelimit.New(RouteAdvicePerIPPerMinute, time.Minute),
	}
	syncAPI := controllers.Sync{
		Regions: d.Regions, Sites: sites, Closures: closureStore, Forums: d.Forum, Magma: d.Magma, Alerts: d.Alerts,
		Log: d.Log,
	}
	health := controllers.Health{Version: d.Version, MagmaEnabled: d.Magma != nil}
	communityAPI := controllers.Community{
		Store: sites, Forums: d.Forum, Log: d.Log, TrustProxy: d.TrustProxy,
		DeviceLimit: ratelimit.New(5, time.Hour), IPLimit: ratelimit.New(300, time.Hour),
	}

	accountAPI := controllers.Account{
		Store: account.Store{DB: d.DB, Poskos: sites, Forums: d.Forum, Closures: closureStore}, Log: d.Log,
	}

	mux := http.NewServeMux()
	deviceLimit := ratelimit.New(SignedPerDevicePerMinute, time.Minute)
	signed := func(pattern string, handler http.HandlerFunc) {
		mux.Handle(pattern, d.Auth.Require(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if ok, retry := deviceLimit.Allow(auth.DeviceFrom(r.Context())); !ok {
				tooMany(w, retry)
				return
			}
			handler(w, r)
		})))
	}
	magmaReader := func(pattern string, handler http.HandlerFunc) {
		signed(pattern, func(w http.ResponseWriter, r *http.Request) {
			if _, ok := d.MagmaAllowedDevices[auth.DeviceFrom(r.Context())]; !ok {
				httpx.Error(w, http.StatusForbidden, "magma_access_denied", "")
				return
			}
			handler(w, r)
		})
	}

	mux.HandleFunc("GET /healthz", health.Show)
	mux.HandleFunc("GET /swagger", controllers.Swagger)
	mux.HandleFunc("GET /swagger/openapi.json", controllers.Swagger)
	mux.HandleFunc("GET /swagger/initialize.js", controllers.Swagger)
	mux.HandleFunc("GET /api/regions", regions.Index)
	mux.HandleFunc("GET /api/pack/{slug}", regions.Pack)
	mux.HandleFunc("GET /api/regions/{slug}/sync", syncAPI.Show)
	mux.HandleFunc("GET /tiles/{file}", regions.Tiles)
	mux.HandleFunc("GET /tiles/vector.json", vector.Catalog)
	mux.HandleFunc("GET /tiles/vector/{z}/{x}/{file}", vector.Tile)

	mux.HandleFunc("GET /api/magma/status", magmaAPI.Status)
	mux.HandleFunc("GET /api/magma/map", magmaAPI.Map)
	mux.HandleFunc("GET /api/magma/history", magmaAPI.History)
	mux.HandleFunc("GET /api/magma/feed/{name}", magmaAPI.Feed)
	mux.HandleFunc("GET /api/magma/hazard-at", magmaAPI.HazardAt)
	mux.HandleFunc("GET /api/magma/press/{route}", magmaAPI.Press)
	if d.Magma == nil {
		mux.HandleFunc("GET /api/magma/var/{code}", magmaAPI.VAR)
	} else {
		magmaReader("GET /api/magma/var/{code}", magmaAPI.VAR)
	}
	mux.HandleFunc("GET /api/alerts", alertAPI.Index)
	mux.HandleFunc("GET /api/alerts/public-key", alertAPI.PublicKey)
	registerIP := ratelimit.New(RegisterPerIPPerHour, time.Hour)
	mux.HandleFunc("POST /api/devices/register", func(w http.ResponseWriter, r *http.Request) {
		if ok, retry := registerIP.Allow(httpx.ClientIP(r, d.TrustProxy)); !ok {
			tooMany(w, retry)
			return
		}
		d.Auth.Register(w, r)
	})
	signed("DELETE /api/devices/me", accountAPI.Delete)
	mux.HandleFunc("GET /api/regions/{slug}/sos-summary", communityAPI.SOSSummary)
	mux.HandleFunc("GET /api/regions/{slug}/closures", closureAPI.Index)
	signed("POST /api/regions/{slug}/closures", closureAPI.Report)
	signed("POST /api/regions/{slug}/closures/{closure}/votes", closureAPI.Vote)

	mux.HandleFunc("GET /api/regions/{slug}/route-advice", routeAPI.Advice)
	mux.HandleFunc("GET /api/evac-points", pointsAPI.Near)
	mux.HandleFunc("GET /api/regions/{slug}/forums", forumAPI.Index)
	mux.HandleFunc("GET /api/forums/{id}/messages", forumAPI.Messages)
	mux.HandleFunc("GET /api/forums/{id}/ws", forumAPI.Socket)
	signed("POST /api/forums/{id}/messages", forumAPI.Post)
	signed("GET /api/forums/{id}/members", forumAPI.Members)
	signed("PUT /api/forums/{id}/presence", forumAPI.Presence)
	signed("PUT /api/forums/name", forumAPI.Rename)

	mux.HandleFunc("GET /api/regions/{slug}/hazard-check", communityAPI.HazardCheck)
	signed("POST /api/regions/{slug}/poskos", communityAPI.Create)
	signed("GET /api/poskos/mine", communityAPI.Mine)
	signed("PUT /api/poskos/{id}", communityAPI.Update)
	signed("POST /api/poskos/{id}/archive", communityAPI.Archive)
	signed("PUT /api/regions/{slug}/sos-summaries/{sos}", communityAPI.UploadSOSSummary)

	return httpx.Middleware(d.Log, httpx.CORS(limitByIP(httpx.Gzip(mux, "/tiles/"), d.TrustProxy)))
}

func limitByIP(next http.Handler, trustProxy httpx.Proxies) http.Handler {
	limiter := ratelimit.New(FloodPerIPPerMinute, time.Minute)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !isCriticalRead(r) {
			if ok, retry := limiter.Allow(httpx.ClientIP(r, trustProxy)); !ok {
				tooMany(w, retry)
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

func tooMany(w http.ResponseWriter, retry time.Duration) {
	w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
	httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
}

func PoskoSource(sites *community.Store) forum.Source {
	return func(ctx context.Context, slug string) ([]forum.Posko, error) {
		pack, err := sites.Pack(ctx, slug, "")
		if err != nil {
			return nil, err
		}
		var out []forum.Posko
		for _, s := range pack.Shelters {
			if s.Type == "posko" && s.Active {
				out = append(out, forum.Posko{
					ID: s.ID, Name: s.Name, Address: s.Address, Description: s.Description, Needs: s.Needs,
					Lat: s.Lat, Lng: s.Lng,
				})
			}
		}
		return out, nil
	}
}
