package routes

import (
	"database/sql"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/chat"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/controllers"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

type Deps struct {
	DB                  *sql.DB
	Log                 *slog.Logger
	Regions             *region.Store
	Auth                *auth.Auth
	Groups              *groups.Service
	Chat                *chat.Service
	Magma               *magma.Aggregator
	MagmaAllowedDevices map[string]struct{}
	Alerts              *alerts.Store
	TrustProxy          bool
	Version             string
}

func New(d Deps) http.Handler {
	sites := community.NewStore(d.DB, d.Regions)
	regions := controllers.Regions{Store: d.Regions, Sites: sites, Log: d.Log}
	magmaAPI := controllers.Magma{Service: d.Magma, Log: d.Log}
	alertAPI := controllers.Alerts{Store: d.Alerts}
	closureStore := closures.NewStore(d.DB, d.Regions)
	closureAPI := controllers.Closures{
		Store: closureStore, Log: d.Log, TrustProxy: d.TrustProxy,
		DeviceLimit: ratelimit.New(20, time.Hour), IPLimit: ratelimit.New(60, time.Hour),
	}
	syncAPI := controllers.Sync{
		Regions: d.Regions, Sites: sites, Closures: closureStore, Magma: d.Magma, Alerts: d.Alerts,
		Log: d.Log,
	}
	health := controllers.Health{Version: d.Version, MagmaEnabled: d.Magma != nil}
	groupAPI := controllers.Groups{
		Svc: d.Groups, Log: d.Log, JoinLimit: ratelimit.New(10, time.Minute),
		JoinIPLim: ratelimit.New(30, time.Minute), TrustProxy: d.TrustProxy,
	}
	communityAPI := controllers.Community{Store: sites, Log: d.Log}
	if d.Chat == nil {
		d.Chat = chat.NewService(d.DB)
	}
	chatAPI := controllers.Chat{Svc: d.Chat, Log: d.Log, PostLimit: ratelimit.New(60, time.Minute)}

	mux := http.NewServeMux()
	signed := func(pattern string, handler http.HandlerFunc) {
		mux.Handle(pattern, d.Auth.Require(handler))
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
	// Status and alerts are public: every phone needs them to stay safe.
	// Phones only read the server's cached copy; MAGMA is polled once.
	// Detailed VAR reports stay limited to MAGMA_ALLOWED_DEVICE_IDS.
	mux.HandleFunc("GET /api/magma/status", magmaAPI.Status)
	if d.Magma == nil {
		mux.HandleFunc("GET /api/magma/var/{code}", magmaAPI.VAR)
	} else {
		magmaReader("GET /api/magma/var/{code}", magmaAPI.VAR)
	}
	mux.HandleFunc("GET /api/alerts", alertAPI.Index)
	mux.HandleFunc("GET /api/alerts/public-key", alertAPI.PublicKey)
	mux.HandleFunc("POST /api/devices/register", d.Auth.Register)
	mux.HandleFunc("GET /api/regions/{slug}/sos-summary", communityAPI.SOSSummary)
	mux.HandleFunc("GET /api/regions/{slug}/closures", closureAPI.Index)
	signed("POST /api/regions/{slug}/closures", closureAPI.Report)
	signed("POST /api/regions/{slug}/closures/{closure}/votes", closureAPI.Vote)

	signed("POST /api/groups", groupAPI.Create)
	signed("GET /api/groups", groupAPI.Index)
	signed("POST /api/groups/join", groupAPI.Join)
	signed("GET /api/groups/{id}", groupAPI.Show)
	signed("GET /api/groups/{id}/invite", groupAPI.Invite)
	signed("PUT /api/groups/{id}/invites", groupAPI.SetInvites)
	signed("PATCH /api/groups/{id}/me", groupAPI.Rename)
	signed("POST /api/groups/{id}/kick/{device}", groupAPI.Kick)
	signed("POST /api/groups/{id}/leave", groupAPI.Leave)
	signed("GET /api/groups/{id}/events", groupAPI.Events)

	signed("PUT /api/devices/me/enc-key", chatAPI.SetEncKey)
	signed("GET /api/groups/{id}/keys", chatAPI.Keys)
	signed("POST /api/groups/{id}/keys", chatAPI.PutKeys)
	signed("GET /api/groups/{id}/messages", chatAPI.List)
	signed("POST /api/groups/{id}/messages", chatAPI.Post)

	signed("GET /api/groups/{id}/shelters", communityAPI.Shelters)
	signed("POST /api/groups/{id}/shelters", communityAPI.Submit)
	signed("PUT /api/groups/{id}/shelters/{site}", communityAPI.Update)
	signed("POST /api/groups/{id}/shelters/{site}/archive", communityAPI.Archive)
	signed("PUT /api/regions/{slug}/sos-summaries/{sos}", communityAPI.UploadSOSSummary)

	return httpx.Middleware(d.Log, limitByIP(httpx.Gzip(mux, "/tiles/"), d.TrustProxy))
}

func limitByIP(next http.Handler, trustProxy bool) http.Handler {
	limiter := ratelimit.New(240, time.Minute)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {

		if !strings.HasPrefix(r.URL.Path, "/tiles/") {
			if ok, retry := limiter.Allow(httpx.ClientIP(r, trustProxy)); !ok {
				w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
				httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}
