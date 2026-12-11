package controllers

import (
	"net/http"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

type Health struct {
	Version      string
	MagmaEnabled bool
}

func (c Health) Show(w http.ResponseWriter, r *http.Request) {
	httpx.JSON(w, http.StatusOK, map[string]any{
		"ok":      true,
		"version": c.Version,
		"magma":   c.MagmaEnabled,
	})
}
