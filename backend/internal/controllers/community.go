package controllers

import (
	"errors"
	"log/slog"
	"math"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Community struct {
	Store       *community.Store
	Forums      *forum.Store
	Log         *slog.Logger
	DeviceLimit *ratelimit.Limiter
	IPLimit     *ratelimit.Limiter
	TrustProxy  httpx.Proxies
}

type poskoBody struct {
	community.Proposal
	ConfirmHazard bool `json:"confirm_hazard"`
}

type poskoView struct {
	community.Shelter
	ForumID string `json:"forum_id,omitempty"`
}

func viewOf(s community.Shelter) poskoView {
	v := poskoView{Shelter: s}
	if s.Kind == "posko" {
		v.ForumID = forum.ForumID(s.RegionSlug, s.ID)
	}
	return v
}

type zoneConflict struct {
	Code    string       `json:"error"`
	Message string       `json:"message"`
	Hazards []hazard.Hit `json:"hazards"`
}

const zoneMessage = "Lokasi ini masih berada di dalam jangkauan zona bahaya. Pastikan kamu yakin sebelum membuat posko di sini, atau pilih titik yang lebih aman."

func (c Community) HazardCheck(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	lat, errLat := strconv.ParseFloat(q.Get("lat"), 64)
	lng, errLng := strconv.ParseFloat(q.Get("lng"), 64)
	if errLat != nil || errLng != nil || math.IsNaN(lat+lng) || math.IsInf(lat+lng, 0) {
		httpx.Error(w, http.StatusBadRequest, "bad_location", "")
		return
	}
	hits, err := c.Store.HazardCheck(r.Context(), r.PathValue("slug"), lat, lng)
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	body := map[string]any{"inside_hazard": len(hits) > 0, "hazards": hits}
	if len(hits) > 0 {
		body["message"] = zoneMessage
	}
	w.Header().Set("Cache-Control", "no-cache")
	httpx.JSON(w, http.StatusOK, body)
}

func (c Community) Create(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !c.allow(w, r, device) {
		return
	}
	var body poskoBody
	if err := httpx.Decode(r, &body); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	body.RegionSlug = r.PathValue("slug")
	site, err := c.Store.Submit(r.Context(), device, body.Proposal, body.ConfirmHazard)
	var zone *community.ZoneError
	if errors.As(err, &zone) {
		httpx.JSON(w, http.StatusConflict, zoneConflict{Code: "inside_hazard_zone", Message: zoneMessage, Hazards: zone.Hits})
		return
	}
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	if c.Forums != nil {
		c.Forums.Refresh(site.RegionSlug)
	}
	httpx.JSON(w, http.StatusOK, viewOf(site))
}

func (c Community) Mine(w http.ResponseWriter, r *http.Request) {
	sites, err := c.Store.Mine(r.Context(), auth.DeviceFrom(r.Context()))
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	views := make([]poskoView, len(sites))
	for i, site := range sites {
		views[i] = viewOf(site)
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, map[string]any{"poskos": views})
}

func (c Community) Update(w http.ResponseWriter, r *http.Request) {
	var details community.Details
	if err := httpx.Decode(r, &details); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	site, err := c.Store.Update(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), details)
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	httpx.JSON(w, http.StatusOK, viewOf(site))
}

func (c Community) Archive(w http.ResponseWriter, r *http.Request) {
	site, err := c.Store.Archive(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	if c.Forums != nil {
		c.Forums.Refresh(site.RegionSlug)
	}
	httpx.JSON(w, http.StatusOK, viewOf(site))
}

func (c Community) allow(w http.ResponseWriter, r *http.Request, device string) bool {
	for _, lim := range []struct {
		l   *ratelimit.Limiter
		key string
	}{{c.DeviceLimit, device}, {c.IPLimit, httpx.ClientIP(r, c.TrustProxy)}} {
		if lim.l == nil {
			continue
		}
		if ok, retry := lim.l.Allow(lim.key); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
			return false
		}
	}
	return true
}

func (c Community) UploadSOSSummary(w http.ResponseWriter, r *http.Request) {
	if err := c.Store.RecordSOS(r.Context(), r.PathValue("slug"), r.PathValue("sos")); err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (c Community) SOSSummary(w http.ResponseWriter, r *http.Request) {
	count, err := c.Store.CountSOS(r.Context(), r.PathValue("slug"))
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	w.Header().Set("Cache-Control", "no-cache")
	httpx.JSON(w, http.StatusOK, map[string]int{"received_last_24h": count})
}

func writeCommunityError(w http.ResponseWriter, log *slog.Logger, err error) {
	switch {
	case errors.Is(err, community.ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, community.ErrInvalid), errors.Is(err, community.ErrSOSInvalid), errors.Is(err, community.ErrOutsideRegion):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, community.ErrLimit), errors.Is(err, community.ErrSOSRegionConflict):
		httpx.Error(w, http.StatusConflict, err.Error(), "")
	case errors.Is(err, community.ErrHazardUnavailable):
		httpx.Error(w, http.StatusServiceUnavailable, err.Error(), "")
	default:
		log.Error("community", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}
