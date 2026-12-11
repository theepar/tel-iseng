package controllers

import (
	"errors"
	"log/slog"
	"net/http"

	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

type Community struct {
	Store *community.Store
	Log   *slog.Logger
}

func (c Community) Shelters(w http.ResponseWriter, r *http.Request) {
	sites, err := c.Store.GroupShelters(r.Context(), r.PathValue("id"), auth.DeviceFrom(r.Context()))
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, map[string]any{"shelters": sites})
}

func (c Community) Submit(w http.ResponseWriter, r *http.Request) {
	var p community.Proposal
	if err := httpx.Decode(r, &p); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	site, err := c.Store.Submit(r.Context(), r.PathValue("id"), auth.DeviceFrom(r.Context()), p)
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	httpx.JSON(w, http.StatusOK, site)
}

func (c Community) Update(w http.ResponseWriter, r *http.Request) {
	var details community.Details
	if err := httpx.Decode(r, &details); err != nil {
		httpx.Error(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	site, err := c.Store.Update(r.Context(), r.PathValue("id"), auth.DeviceFrom(r.Context()), r.PathValue("site"), details)
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	httpx.JSON(w, http.StatusOK, site)
}

func (c Community) Archive(w http.ResponseWriter, r *http.Request) {
	site, err := c.Store.Archive(r.Context(), r.PathValue("id"), auth.DeviceFrom(r.Context()), r.PathValue("site"))
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}
	httpx.JSON(w, http.StatusOK, site)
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
	case errors.Is(err, community.ErrInvalid), errors.Is(err, community.ErrSOSInvalid):
		httpx.Error(w, http.StatusBadRequest, err.Error(), "")
	case errors.Is(err, community.ErrSOSRegionConflict):
		httpx.Error(w, http.StatusConflict, err.Error(), "")
	default:
		log.Error("community", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
	}
}
