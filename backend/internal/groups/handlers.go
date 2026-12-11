package groups

import (
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

// Handlers exposes the service over HTTP. Every route must be wrapped with
// auth.Require so the device id in the context is verified.
type Handlers struct {
	Svc        *Service
	Log        *slog.Logger
	JoinLimit  *ratelimit.Limiter // per device: guessing codes
	TrustProxy bool
	JoinIPLim  *ratelimit.Limiter // per IP
}

func (h *Handlers) Register(mux *http.ServeMux, wrap func(http.Handler) http.Handler) {
	handle := func(pattern string, fn http.HandlerFunc) { mux.Handle(pattern, wrap(fn)) }
	handle("POST /api/groups", h.create)
	handle("GET /api/groups", h.mine)
	handle("POST /api/groups/join", h.join)
	handle("GET /api/groups/{id}", h.get)
	handle("GET /api/groups/{id}/invite", h.invite)
	handle("PATCH /api/groups/{id}/me", h.rename)
	handle("POST /api/groups/{id}/kick/{device}", h.kick)
	handle("POST /api/groups/{id}/leave", h.leave)
	handle("GET /api/groups/{id}/events", h.events)
}

func (h *Handlers) fail(w http.ResponseWriter, err error) {
	status := http.StatusInternalServerError
	switch {
	case errors.Is(err, ErrNotFound):
		status = http.StatusNotFound
	case errors.Is(err, ErrInvalidCode), errors.Is(err, ErrBadVoucher):
		status = http.StatusForbidden
	case errors.Is(err, ErrInvalidName), errors.Is(err, ErrSelfKick), errors.Is(err, ErrMissingProof):
		status = http.StatusBadRequest
	case errors.Is(err, ErrNotMember):
		status = http.StatusNotFound
	case errors.Is(err, ErrGroupFull), errors.Is(err, ErrTooMany):
		status = http.StatusConflict
	}
	if status == http.StatusInternalServerError {
		h.Log.Error("groups", "err", err)
		httpx.Error(w, status, "internal", "")
		return
	}
	httpx.Error(w, status, err.Error(), "")
}

func (h *Handlers) create(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name        string `json:"name"`
		DisplayName string `json:"display_name"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	g, err := h.Svc.Create(r.Context(), auth.DeviceFrom(r.Context()), req.Name, req.DisplayName)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, g)
}

func (h *Handlers) mine(w http.ResponseWriter, r *http.Request) {
	list, err := h.Svc.Mine(r.Context(), auth.DeviceFrom(r.Context()))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"groups": list})
}

func (h *Handlers) join(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if !h.allowJoin(w, r, device) {
		return
	}
	var req JoinRequest
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	req.GroupID = strings.ToLower(strings.TrimSpace(req.GroupID))
	g, err := h.Svc.Join(r.Context(), device, req)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, g)
}

func (h *Handlers) allowJoin(w http.ResponseWriter, r *http.Request, device string) bool {
	for _, lim := range []struct {
		l   *ratelimit.Limiter
		key string
	}{{h.JoinLimit, device}, {h.JoinIPLim, httpx.ClientIP(r, h.TrustProxy)}} {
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

func (h *Handlers) get(w http.ResponseWriter, r *http.Request) {
	g, err := h.Svc.Get(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, g)
}

func (h *Handlers) invite(w http.ResponseWriter, r *http.Request) {
	code, until, err := h.Svc.Invite(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{
		"group_id":    r.PathValue("id"),
		"code":        code,
		"valid_until": until.UTC().Format(time.RFC3339),
	})
}

func (h *Handlers) rename(w http.ResponseWriter, r *http.Request) {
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

func (h *Handlers) kick(w http.ResponseWriter, r *http.Request) {
	res, err := h.Svc.Kick(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), r.PathValue("device"))
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, res)
}

func (h *Handlers) leave(w http.ResponseWriter, r *http.Request) {
	if err := h.Svc.Leave(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id")); err != nil {
		h.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Handlers) events(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	list, err := h.Svc.Events(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), after)
	if err != nil {
		h.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"events": list})
}
