package controllers

import (
	"log/slog"
	"net/http"
	"regexp"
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
