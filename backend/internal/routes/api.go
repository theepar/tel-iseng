package routes

import (
	"crypto/rand"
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
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/seal"
)

const RegisterPerIPPerHour = 60

type Deps struct {
	DB      *sql.DB
	Log     *slog.Logger
	Regions *region.Store
	Auth    *auth.Auth
	Groups  *groups.Service
	Chat    *chat.Service
	// Seal seals public forum messages at rest. Tests may leave it nil, which
	// uses a random key that is lost on restart. Forum overrides the store.
	Seal                *seal.Sealer
	Forum               *forum.Store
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
	if d.Forum == nil {
		if d.Seal == nil {
			key := make([]byte, 32)
			rand.Read(key)
			d.Seal, _ = seal.New(key)
		}
		d.Forum = forum.NewStore(d.DB, d.Regions, d.Seal)
	}
	forumAPI := controllers.Forums{
		Store: d.Forum, Log: d.Log, Identify: d.Auth.Identify, TrustProxy: d.TrustProxy,
		CreateDeviceLimit: ratelimit.New(10, time.Hour), CreateIPLimit: ratelimit.New(30, time.Hour),
		PostDeviceLimit: ratelimit.New(20, time.Minute), PostIPLimit: ratelimit.New(120, time.Minute),
		PostIPDayLimit: ratelimit.New(3000, 24*time.Hour),
	}
	syncAPI := controllers.Sync{
		Regions: d.Regions, Sites: sites, Closures: closureStore, Forums: d.Forum, Magma: d.Magma, Alerts: d.Alerts,
		Log: d.Log,
	}
	health := controllers.Health{Version: d.Version, MagmaEnabled: d.Magma != nil}
	groupAPI := controllers.Groups{
		Svc: d.Groups, Log: d.Log, TrustProxy: d.TrustProxy,

		JoinLimit:    ratelimit.New(10, 10*time.Minute),
		JoinIPLim:    ratelimit.New(30, 10*time.Minute),
		JoinGroupLim: ratelimit.New(200, 10*time.Minute),

		ChangeDeviceLim: ratelimit.New(20, 10*time.Minute),
		ChangeGroupLim:  ratelimit.New(10, 10*time.Minute),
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

	mux.HandleFunc("GET /api/magma/status", magmaAPI.Status)
	if d.Magma == nil {
		mux.HandleFunc("GET /api/magma/var/{code}", magmaAPI.VAR)
	} else {
		magmaReader("GET /api/magma/var/{code}", magmaAPI.VAR)
	}
	mux.HandleFunc("GET /api/alerts", alertAPI.Index)
	mux.HandleFunc("GET /api/alerts/public-key", alertAPI.PublicKey)
	registerLimit := ratelimit.New(RegisterPerIPPerHour, time.Hour)
	mux.HandleFunc("POST /api/devices/register", func(w http.ResponseWriter, r *http.Request) {
		if ok, retry := registerLimit.Allow(httpx.ClientIP(r, d.TrustProxy)); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
			return
		}
		d.Auth.Register(w, r)
	})
	mux.HandleFunc("GET /api/regions/{slug}/sos-summary", communityAPI.SOSSummary)
	mux.HandleFunc("GET /api/regions/{slug}/closures", closureAPI.Index)
	signed("POST /api/regions/{slug}/closures", closureAPI.Report)
	signed("POST /api/regions/{slug}/closures/{closure}/votes", closureAPI.Vote)

	// Public forums: reads need no signature, writes need a registered device.
	mux.HandleFunc("GET /api/regions/{slug}/forums", forumAPI.Index)
	signed("POST /api/regions/{slug}/forums", forumAPI.Create)
	signed("POST /api/forums/{id}/close", forumAPI.Close)
	mux.HandleFunc("GET /api/forums/{id}/messages", forumAPI.Messages)
	signed("POST /api/forums/{id}/messages", forumAPI.Post)

	signed("POST /api/groups", groupAPI.Create)
	signed("GET /api/groups", groupAPI.Index)
	signed("POST /api/groups/join", groupAPI.Join)
	signed("GET /api/groups/{id}", groupAPI.Show)
	signed("GET /api/groups/{id}/invite", groupAPI.Invite)
	signed("PUT /api/groups/{id}/invites", groupAPI.SetInvites)
	signed("PUT /api/groups/{id}/code", groupAPI.SetCode)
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
