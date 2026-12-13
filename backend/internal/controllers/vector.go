package controllers

import (
	"database/sql"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

type VectorMaps struct {
	store   *region.Store
	db      *sql.DB
	version string
	log     *slog.Logger
}

func NewVectorMaps(store *region.Store, log *slog.Logger) VectorMaps {
	db, version, err := store.OpenVectorArchive()
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		log.Error("open vector archive", "err", err)
	}
	return VectorMaps{store: store, db: db, version: version, log: log}
}

func (c VectorMaps) Catalog(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-cache")
	if c.db == nil {
		httpx.Error(w, http.StatusNotFound, "vector_maps_unavailable", "")
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{
		"version": c.version, "max_zoom": 14, "packs": c.store.VectorPacks(),
	})
}

func (c VectorMaps) Tile(w http.ResponseWriter, r *http.Request) {
	if c.db == nil {
		httpx.Error(w, http.StatusNotFound, "vector_maps_unavailable", "")
		return
	}
	yPart, supported := strings.CutSuffix(r.PathValue("file"), ".pbf")
	z, zErr := strconv.Atoi(r.PathValue("z"))
	x, xErr := strconv.Atoi(r.PathValue("x"))
	y, yErr := strconv.Atoi(yPart)
	if !supported || zErr != nil || xErr != nil || yErr != nil ||
		z < 0 || z > 14 || x < 0 || y < 0 || x >= 1<<z || y >= 1<<z {
		httpx.Error(w, http.StatusBadRequest, "invalid_tile_coordinates", "")
		return
	}
	if version := r.URL.Query().Get("v"); version != "" && version != c.version {
		httpx.Error(w, http.StatusNotFound, "vector_version_changed", "")
		return
	}
	var tile []byte
	err := c.db.QueryRowContext(r.Context(), "SELECT tile_data FROM tiles WHERE zoom_level = ? AND tile_column = ? AND tile_row = ?", z, x, (1<<z)-1-y).Scan(&tile)
	if errors.Is(err, sql.ErrNoRows) {
		w.Header().Set("Cache-Control", "public, max-age=86400")
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if err != nil {
		c.log.Error("read vector tile", "err", err)
		httpx.Error(w, http.StatusServiceUnavailable, "tile_unavailable", "")
		return
	}
	w.Header().Set("Content-Type", "application/vnd.mapbox-vector-tile")
	w.Header().Set("Cache-Control", "public, max-age=86400")
	if len(tile) > 1 && tile[0] == 0x1f && tile[1] == 0x8b {
		w.Header().Set("Content-Encoding", "gzip")
	}
	w.Header().Set("Content-Length", strconv.Itoa(len(tile)))
	_, _ = w.Write(tile)
}
