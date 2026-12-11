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
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

// alertPage matches the LIMIT in alerts.Store.List.
const alertPage = 100

// Sync answers "what changed since my versions?" in one request, so a phone
// that just got signal back pays one round trip and, when nothing changed,
// an empty 204.
//
// Pack, tiles and road closures are public. MAGMA status and alerts are added only for a
// signed request from an approved device. A signature that fails (for
// example a wrong phone clock) never blocks the public parts.
type Sync struct {
	Regions      *region.Store
	Sites        *community.Store
	Closures     *closures.Store
	Magma        *magma.Aggregator
	Alerts       *alerts.Store
	Auth         *auth.Auth
	MagmaAllowed map[string]struct{}
	Log          *slog.Logger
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
	Pack     *region.Pack    `json:"pack,omitempty"`
	Tiles    *syncTiles      `json:"tiles,omitempty"`
	// Auth explains why the signed parts were skipped, e.g. bad_timestamp.
	Auth string `json:"auth,omitempty"`
}

func (c Sync) Show(w http.ResponseWriter, r *http.Request) {
	slug := r.PathValue("slug")
	q := r.URL.Query()
	cursor, okAlerts := parseCursor(q.Get("alerts"))
	closureCursor, okClosures := parseCursor(q.Get("closures"))
	if !okAlerts || !okClosures {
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

	if c.Closures != nil {
		d, err := c.Closures.Changes(r.Context(), slug, closureCursor)
		if err != nil {
			c.Log.Warn("sync closures", "err", err)
			httpx.Error(w, http.StatusInternalServerError, "internal", "")
			return
		}
		out.Closures = d
	}

	if r.Header.Get(auth.HeaderDeviceID) != "" {
		id, err := c.Auth.Identify(r)
		switch {
		case err != nil:
			out.Auth = err.Error()
		case !c.allowed(id):
			out.Auth = "magma_access_denied"
		default:
			if err := c.addSigned(r, &out, q.Get("magma"), cursor); err != nil {
				c.Log.Warn("sync signed parts", "err", err)
				httpx.Error(w, http.StatusInternalServerError, "internal", "")
				return
			}
		}
	}

	if out == (syncResponse{}) {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	httpx.JSON(w, http.StatusOK, out)
}

func (c Sync) allowed(id string) bool {
	_, ok := c.MagmaAllowed[id]
	return ok
}

func (c Sync) addSigned(r *http.Request, out *syncResponse, magmaVersion string, cursor int64) error {
	if c.Magma != nil {
		// Status reads only the local cache; it never calls MAGMA upstream.
		if st, err := c.Magma.Status(r.Context()); err == nil {
			// Hash the content only: every poll moves fetched_at and expires_at,
			// and resending an unchanged status each poll wastes data.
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
