package controllers

import (
	"encoding/base64"
	"errors"
	"log/slog"
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/chat"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/ratelimit"
)

type Chat struct {
	Svc       *chat.Service
	Log       *slog.Logger
	PostLimit *ratelimit.Limiter
}

func (c Chat) fail(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, chat.ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error(), "")
	case errors.Is(err, chat.ErrInvalid), errors.Is(err, chat.ErrBadEncKey), errors.Is(err, chat.ErrNoRecipientKey):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, chat.ErrUnknownEpoch), errors.Is(err, chat.ErrEpochTaken):
		httpx.Error(w, http.StatusConflict, err.Error(), "")
	default:
		c.Log.Error("chat", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}

func (c Chat) SetEncKey(w http.ResponseWriter, r *http.Request) {
	var req struct {
		EncPub string `json:"enc_pub"`
		Sig    string `json:"sig"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	pub, err1 := base64.StdEncoding.DecodeString(req.EncPub)
	sig, err2 := base64.StdEncoding.DecodeString(req.Sig)
	if err1 != nil || err2 != nil {
		c.fail(w, chat.ErrBadEncKey)
		return
	}
	if err := c.Svc.SetEncKey(r.Context(), auth.DeviceFrom(r.Context()), pub, sig); err != nil {
		c.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (c Chat) Keys(w http.ResponseWriter, r *http.Request) {
	st, err := c.Svc.Keys(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"))
	if err != nil {
		c.fail(w, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, st)
}

func (c Chat) PutKeys(w http.ResponseWriter, r *http.Request) {
	var up chat.KeyUpload
	if err := httpx.Decode(r, &up); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	n, err := c.Svc.PutKeys(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), up)
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]int{"stored": n})
}

func (c Chat) Post(w http.ResponseWriter, r *http.Request) {
	device := auth.DeviceFrom(r.Context())
	if c.PostLimit != nil {
		if ok, retry := c.PostLimit.Allow(device); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
			httpx.Error(w, http.StatusTooManyRequests, "rate_limited", "")
			return
		}
	}
	var p chat.Post
	if err := httpx.Decode(r, &p); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	m, err := c.Svc.Post(r.Context(), device, r.PathValue("id"), p)
	if err != nil {
		c.fail(w, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, m)
}

func (c Chat) List(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	list, err := c.Svc.List(r.Context(), auth.DeviceFrom(r.Context()), r.PathValue("id"), after)
	if err != nil {
		c.fail(w, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, map[string]any{"messages": list})
}
