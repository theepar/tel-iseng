package controllers

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Groups struct {
	Svc        *groups.Service
	Log        *slog.Logger
	JoinLimit  *ratelimit.Limiter
	TrustProxy bool
	JoinIPLim  *ratelimit.Limiter

	JoinGroupLim *ratelimit.Limiter

	ChangeDeviceLim *ratelimit.Limiter
	ChangeGroupLim  *ratelimit.Limiter
}

func (h *Groups) fail(w http.ResponseWriter, err error) {
	status := http.StatusInternalServerError
	switch {
	case errors.Is(err, groups.ErrNotFound):
		status = http.StatusNotFound
	case errors.Is(err, groups.ErrInvitesOff):
		status = http.StatusForbidden
	case errors.Is(err, groups.ErrInvalidCode), errors.Is(err, groups.ErrBadVoucher),
		errors.Is(err, groups.ErrNobodyOlder), errors.Is(err, groups.ErrVoterNotOlder):
		status = http.StatusForbidden
	case errors.Is(err, groups.ErrInvalidName), errors.Is(err, groups.ErrSelfKick), errors.Is(err, groups.ErrMissingProof),
		errors.Is(err, groups.ErrCodeFormat):
		status = http.StatusBadRequest
	case errors.Is(err, groups.ErrNotMember):
		status = http.StatusNotFound
	case errors.Is(err, groups.ErrGroupFull), errors.Is(err, groups.ErrTooMany):
		status = http.StatusConflict
	}
	if status == http.StatusInternalServerError {
		h.Log.Error("groups", "err", err)
		httpx.Error(w, status, "internal", "")
		return
	}
	httpx.Error(w, status, err.Error(), "")
}

func (h *Groups) Create(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name        string `json:"name"`
		DisplayName string `json:"display_name"`
		Code        string `json:"code"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	g, err := h.Svc.CreateWithCode(r.Context(), auth.DeviceFrom(r.Context()), req.Name, req.DisplayName, req.Code)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, g)
}

func (h *Groups) Index(w http.ResponseWriter, r *http.Request) {
	list, err := h.Svc.Mine(r.Context(), auth.DeviceFrom(r.Context()))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"groups": list})
}

func (h *Groups) Join(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !h.allowJoin(w, h.JoinLimit, device) || !h.allowJoin(w, h.JoinIPLim, httpx.ClientIP(r, h.TrustProxy)) {
		return
	}
	var req groups.JoinRequest
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	req.GroupID = strings.ToLower(strings.TrimSpace(req.GroupID))
	if h.JoinGroupLim != nil {
		if blocked, retry := h.JoinGroupLim.Blocked(req.GroupID); blocked {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
			return
		}
	}
	g, err := h.Svc.Join(r.Context(), device, req)
	if err != nil {
		if h.JoinGroupLim != nil && (errors.Is(err, groups.ErrInvalidCode) || errors.Is(err, groups.ErrBadVoucher)) {
			h.JoinGroupLim.Hit(req.GroupID)
		}
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, g)
}

func (h *Groups) allowJoin(w http.ResponseWriter, lim *ratelimit.Limiter, key string) bool {
	if lim == nil {
		return true
	}
	if ok, retry := lim.Allow(key); !ok {
		w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
		httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
		return false
	}
	return true
}

func (h *Groups) allowChange(w http.ResponseWriter, r *http.Request, device string) bool {
	if !h.allowJoin(w, h.ChangeDeviceLim, device) {
		return false
	}
	return h.allowJoin(w, h.ChangeGroupLim, r.PathValue("id")+"|"+device)
}

func (h *Groups) Show(w http.ResponseWriter, r *http.Request) {
	g, err := h.Svc.Get(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, g)
}

func (h *Groups) Invite(w http.ResponseWriter, r *http.Request) {
	inv, err := h.Svc.Invite(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		h.fail(w, err)
		return
	}
	body := map[string]any{
		"group_id":  r.PathValue("id"),
		"code_mode": inv.Mode,
		"code":      inv.Code,
	}
	if !inv.ValidUntil.IsZero() {
		body["valid_until"] = inv.ValidUntil.UTC().Format(time.RFC3339)
	}
	httpx.JSON(w, http.StatusOK, body)
}

func (h *Groups) SetCode(w http.ResponseWriter, r *http.Request) {
	if !h.allowChange(w, r, auth.DeviceFrom(r.Context())) {
		return
	}
	var req struct {
		Code *string `json:"code"`
		Mode string  `json:"mode"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	if req.Mode != "" && req.Mode != groups.CodeModeRotating && req.Mode != groups.CodeModeFixed {
		httpx.Error(w, http.StatusBadRequest, "bad_body", "mode must be rotating or fixed")
		return
	}
	code := ""
	if req.Code != nil {
		code = *req.Code
	}
	switch {
	case req.Mode == groups.CodeModeRotating && code != "":
		httpx.Error(w, http.StatusBadRequest, "bad_body", "code must be empty when mode is rotating")
		return
	case req.Mode == groups.CodeModeFixed && code == "", req.Mode == "" && req.Code == nil:
		httpx.Error(w, http.StatusBadRequest, "bad_body", "code is required")
		return
	}
	mode, err := h.Svc.SetCode(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), code)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]string{"code_mode": mode})
}

func (h *Groups) SetInvites(w http.ResponseWriter, r *http.Request) {
	if !h.allowChange(w, r, auth.DeviceFrom(r.Context())) {
		return
	}
	var req struct {
		Enabled *bool `json:"enabled"`
	}
	if err := httpx.Decode(r, &req); err != nil || req.Enabled == nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", "enabled is required")
		return
	}
	if err := h.Svc.SetInvites(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), *req.Enabled); err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]bool{"invites_enabled": *req.Enabled})
}

func (h *Groups) Rename(w http.ResponseWriter, r *http.Request) {
	if !h.allowChange(w, r, auth.DeviceFrom(r.Context())) {
		return
	}
	var req struct {
		DisplayName string `json:"display_name"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	if err := h.Svc.Rename(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), req.DisplayName); err != nil {
		h.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Groups) Kick(w http.ResponseWriter, r *http.Request) {
	res, err := h.Svc.Kick(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), r.PathValue("device"))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, res)
}

func (h *Groups) Leave(w http.ResponseWriter, r *http.Request) {
	if err := h.Svc.Leave(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id")); err != nil {
		h.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Groups) Events(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	list, err := h.Svc.Events(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), after)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"events": list})
}
