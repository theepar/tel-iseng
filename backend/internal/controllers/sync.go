package controllers

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const alertPage = 100

type Sync struct {
	Regions  *region.Store
	Sites    *community.Store
	Closures *closures.Store
	Forums   *forum.Store
	Magma    *magma.Aggregator
	Alerts   *alerts.Store
	Log      *slog.Logger
}

type syncTiles struct {
	Version   string `json:"version"`
	URL       string `json:"url"`
	SizeBytes int64  `json:"size_bytes"`
}

type syncMagma struct {
	Version string        `json:"version"`
	Status  *magma.Status `json:"status"`
}

type syncAlerts struct {
	Cursor int64           `json:"cursor"`
	Items  []alerts.Signed `json:"items"`
	More   bool            `json:"more"`
}

type syncResponse struct {
	Alerts   *syncAlerts     `json:"alerts,omitempty"`
	Magma    *syncMagma      `json:"magma,omitempty"`
	Closures *closures.Delta `json:"closures,omitempty"`
	Forums   *forum.Delta    `json:"forums,omitempty"`
	Pack     *region.Pack    `json:"pack,omitempty"`
	Tiles    *syncTiles      `json:"tiles,omitempty"`

	BaseTiles *syncTiles `json:"base_tiles,omitempty"`
}

func (c Sync) Show(w http.ResponseWriter, r *http.Request) {
	slug := r.PathValue("slug")
	q := r.URL.Query()
	cursor, okAlerts := parseCursor(q.Get("alerts"))
	closureCursor, okClosures := parseCursor(q.Get("closures"))
	forumCursor, okForums := parseCursor(q.Get("forums"))
	if !okAlerts || !okClosures || !okForums {
		httpx.Error(w, http.StatusBadRequest, "bad_cursor", "")
		return
	}

	pack, err := c.Sites.Pack(r.Context(), slug, q.Get("pack"))
	if errors.Is(err, community.ErrNotFound) {
		httpx.Error(w, http.StatusNotFound, "region_not_found", "")
		return
	}
	if err != nil {
		writeCommunityError(w, c.Log, err)
		return
	}

	var out syncResponse
	if pack.Region != nil {
		out.Pack = pack
	}
	if base := c.Regions.Get(slug); base != nil && base.Region.TilesURL != "" {
		version := strconv.FormatInt(base.Region.TilesSizeBytes, 10)
		if version != q.Get("tiles") {
			out.Tiles = &syncTiles{Version: version, URL: base.Region.TilesURL, SizeBytes: base.Region.TilesSizeBytes}
		}
	}

	if bm := c.Regions.Basemap(); bm != nil {
		if bm.TilesVersion != q.Get("base_tiles") {
			out.BaseTiles = &syncTiles{Version: bm.TilesVersion, URL: bm.TilesURL, SizeBytes: bm.TilesSizeBytes}
		}
	}

	if c.Closures != nil {
		d, err := c.Closures.Changes(r.Context(), slug, closureCursor)
		if err != nil {
			c.Log.Warn("sync closures", "err", err)
			httpx.Error(w, http.StatusInternalServerError, "internal", "")
			return
		}
		out.Closures = d
	}

	if c.Forums != nil {
		d, err := c.Forums.Changes(r.Context(), slug, forumCursor)
		if err != nil {
			c.Log.Warn("sync forums", "err", err)
			httpx.Error(w, http.StatusInternalServerError, "internal", "")
			return
		}
		out.Forums = d
	}

	if err := c.addHazards(r, &out, q.Get("magma"), cursor); err != nil {
		c.Log.Warn("sync hazards", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal", "")
		return
	}

	if out == (syncResponse{}) {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	httpx.JSON(w, http.StatusOK, out)
}

func (c Sync) addHazards(r *http.Request, out *syncResponse, magmaVersion string, cursor int64) error {
	if c.Magma != nil {

		if st, err := c.Magma.Status(r.Context()); err == nil {

			content := *st
			content.FetchedAt, content.ExpiresAt = time.Time{}, time.Time{}
			b, err := json.Marshal(content)
			if err != nil {
				return err
			}
			sum := sha256.Sum256(b)
			if version := hex.EncodeToString(sum[:])[:12]; version != magmaVersion {
				out.Magma = &syncMagma{Version: version, Status: st}
			}
		} else if !errors.Is(err, magma.ErrNoData) {
			return err
		}
	}
	if c.Alerts != nil {
		items, err := c.Alerts.List(r.Context(), cursor)
		if err != nil {
			return err
		}
		if len(items) > 0 {
			out.Alerts = &syncAlerts{Cursor: items[len(items)-1].Seq, Items: items, More: len(items) == alertPage}
		}
	}
	return nil
}
