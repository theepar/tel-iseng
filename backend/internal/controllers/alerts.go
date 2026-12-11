package controllers

import (
	"net/http"
	"strconv"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

type Alerts struct {
	Store *alerts.Store
}

func (c Alerts) Index(w http.ResponseWriter, r *http.Request) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	list, err := c.Store.List(r.Context(), after)
	if err != nil {
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"alerts": list})
}

func (c Alerts) PublicKey(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, map[string]string{"alg": "ed25519", "public_key": c.Store.PublicKey()})
}
