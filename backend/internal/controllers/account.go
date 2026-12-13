package controllers

import (
	"log/slog"
	"net/http"

	"github.com/theepar/tel-iseng/backend/internal/account"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

type Account struct {
	Store account.Store
	Log   *slog.Logger
}

func (a Account) Delete(w http.ResponseWriter, r *http.Request) {
	result, err := a.Store.Delete(r.Context(), auth.DeviceFrom(r.Context()))
	if err != nil {
		a.Log.Error("delete account", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}
	httpx.JSON(w, http.StatusOK, result)
}
