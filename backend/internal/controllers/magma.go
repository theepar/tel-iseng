package controllers

import (
	"errors"
	"log/slog"
	"net/http"
	"regexp"
	"strconv"
	"strings"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
)

type Magma struct {
	Service *magma.Aggregator
	Log     *slog.Logger
}

var volcanoCodeRe = regexp.MustCompile(`^[A-Z]{3}$`)

func (c Magma) Status(w http.ResponseWriter, r *http.Request) {
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	st, err := c.Service.Status(r.Context())
	if err != nil {
		c.Log.Warn("magma status", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, st)
}

func (c Magma) Map(w http.ResponseWriter, r *http.Request) {
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	data, err := c.Service.Map(r.Context())
	if err != nil {
		c.Log.Warn("magma map", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, data)
}

func (c Magma) Feed(w http.ResponseWriter, r *http.Request) {
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	feed, err := c.Service.Feed(r.Context(), r.PathValue("name"))
	c.writeFeed(w, feed, err)
}

func (c Magma) Press(w http.ResponseWriter, r *http.Request) {
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	feed, err := c.Service.Press(r.Context(), r.PathValue("route"))
	c.writeFeed(w, feed, err)
}

func (c Magma) HazardAt(w http.ResponseWriter, r *http.Request) {
	lat, errLat := strconv.ParseFloat(r.URL.Query().Get("lat"), 64)
	lng, errLng := strconv.ParseFloat(r.URL.Query().Get("lng"), 64)
	if errLat != nil || errLng != nil || !(lat >= -11.5 && lat <= 6.5 && lng >= 94.5 && lng <= 141.5) {
		httpx.Error(w, http.StatusBadRequest, "bad_location", "")
		return
	}
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	feed, err := c.Service.HazardAt(r.Context(), lat, lng)
	c.writeFeed(w, feed, err)
}

func (c Magma) writeFeed(w http.ResponseWriter, feed *magma.Feed, err error) {
	switch {
	case errors.Is(err, magma.ErrUnknownFeed):
		httpx.Error(w, http.StatusNotFound, "unknown_feed", "")
	case err != nil:
		c.Log.Warn("magma feed", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
	default:
		httpx.JSON(w, http.StatusOK, feed)
	}
}

func (c Magma) History(w http.ResponseWriter, r *http.Request) {
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	data, err := c.Service.History(r.Context())
	if err != nil {
		c.Log.Warn("magma history", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, data)
}

func (c Magma) VAR(w http.ResponseWriter, r *http.Request) {
	code := strings.ToUpper(r.PathValue("code"))
	if !volcanoCodeRe.MatchString(code) {
		httpx.Error(w, http.StatusBadRequest, "bad_code", "")
		return
	}
	if c.Service == nil {
		httpx.Error(w, http.StatusServiceUnavailable, "magma_disabled", "")
		return
	}
	rep, err := c.Service.Var(r.Context(), code)
	if err != nil {
		c.Log.Warn("magma var", "code", code, "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "magma_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, rep)
}
