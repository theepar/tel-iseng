// Package closures stores crowd-reported road closures. A report becomes
// visible after MinConfirm distinct devices confirm it, and disappears when
// MinConfirm devices mark the road open or nobody reconfirms it in time.
package closures

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"math"
	"slices"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	// MinConfirm is the number of distinct devices needed to show a closure
	// and, separately, to remove it again.
	MinConfirm = 2
	// MergeRadiusM merges a new report into an open one of the same kind.
	MergeRadiusM = 50
	PendingTTL   = 2 * time.Hour
	ActiveTTL    = 12 * time.Hour
	// Retain keeps removed closures so clients can learn about the removal.
	Retain = 3 * 24 * time.Hour
	// PageSize caps one delta page.
	PageSize = 200
	// MaxActive caps a full reload. A region never has this many real closures.
	MaxActive = 1000
)

var Kinds = []string{"blocked", "flood", "landslide", "lahar", "debris"}

var (
	ErrNotFound = errors.New("closure_not_found")
	ErrInvalid  = errors.New("bad_closure")
)

type Closure struct {
	ID            string  `json:"id"`
	Kind          string  `json:"kind"`
	Lat           float64 `json:"lat"`
	Lng           float64 `json:"lng"`
	State         string  `json:"state"`
	Confirmations int     `json:"confirmations"`
	UpdatedAt     int64   `json:"updated_at"`
	ExpiresAt     int64   `json:"expires_at"`
}

// Delta is what a client needs to bring its closure list up to Cursor.
// With Reset the client replaces its whole list with Items.
type Delta struct {
	Cursor  int64     `json:"cursor"`
	Reset   bool      `json:"reset,omitempty"`
	Items   []Closure `json:"items"`
	Removed []string  `json:"removed"`
	More    bool      `json:"more,omitempty"`
}

type Store struct {
	db      *sql.DB
	regions *region.Store
	Now     func() time.Time
}

func NewStore(db *sql.DB, regions *region.Store) *Store {
	return &Store{db: db, regions: regions, Now: time.Now}
}

// Report records that deviceID sees a closure at lat/lng. A report within
// MergeRadiusM of a live closure of the same kind confirms that one instead.
func (s *Store) Report(ctx context.Context, slug, deviceID string, lat, lng float64, kind string) (*Closure, error) {
	reg := s.regions.Get(slug)
	if reg == nil {
		return nil, ErrNotFound
	}
	if !slices.Contains(Kinds, kind) || math.IsNaN(lat) || math.IsNaN(lng) || !geo.InBBox(reg.Region.BBox, lat, lng) {
		return nil, ErrInvalid
	}
	now := s.Now().Unix()

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, slug, now); err != nil {
		return nil, err
	}

	id, err := nearest(ctx, tx, slug, kind, lat, lng, now)
	if err != nil {
		return nil, err
	}
	if id == "" {
		id = newID()
		_, err = tx.ExecContext(ctx, `INSERT INTO road_closures
			(id, region_slug, kind, lat, lng, state, created_at, updated_at, expires_at)
			VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?)`,
			id, slug, kind, lat, lng, now, now, now+int64(PendingTTL/time.Second))
		if err != nil {
			return nil, err
		}
	}
	c, err := vote(ctx, tx, id, deviceID, true, now)
	if err != nil {
		return nil, err
	}
	return c, tx.Commit()
}

// Vote records whether deviceID still sees the closure (blocked) or found the
// road open again.
func (s *Store) Vote(ctx context.Context, slug, id, deviceID string, blocked bool) (*Closure, error) {
	now := s.Now().Unix()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, slug, now); err != nil {
		return nil, err
	}
	var state string
	err = tx.QueryRowContext(ctx, `SELECT state FROM road_closures WHERE id = ? AND region_slug = ?`, id, slug).Scan(&state)
	if errors.Is(err, sql.ErrNoRows) || state == "open" || state == "expired" {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	c, err := vote(ctx, tx, id, deviceID, blocked, now)
	if err != nil {
		return nil, err
	}
	return c, tx.Commit()
}

// Changes returns the visible changes after cursor. Cursor 0, or a cursor
// older than the cleanup watermark, returns the full active list with Reset.
// A nil Delta means nothing changed.
func (s *Store) Changes(ctx context.Context, slug string, cursor int64) (*Delta, error) {
	if s.regions.Get(slug) == nil {
		return nil, ErrNotFound
	}
	now := s.Now().Unix()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, slug, now); err != nil {
		return nil, err
	}

	var purged, top int64
	tx.QueryRowContext(ctx, `SELECT value FROM road_closure_meta WHERE key = 'purged_seq'`).Scan(&purged)
	if err := tx.QueryRowContext(ctx, `SELECT COALESCE(MAX(seq), 0) FROM road_closures`).Scan(&top); err != nil {
		return nil, err
	}
	top = max(top, purged)

	var d *Delta
	if cursor <= 0 || cursor < purged || cursor > top {
		d, err = fullList(ctx, tx, slug, top)
	} else {
		d, err = since(ctx, tx, slug, cursor)
	}
	if err != nil {
		return nil, err
	}
	return d, tx.Commit()
}

func fullList(ctx context.Context, tx *sql.Tx, slug string, top int64) (*Delta, error) {
	items, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c
		WHERE region_slug = ? AND state = 'active' ORDER BY seq LIMIT ?`, slug, MaxActive))
	if err != nil {
		return nil, err
	}
	if len(items) == 0 && top == 0 {
		return nil, nil
	}
	return &Delta{Cursor: top, Reset: true, Items: items, Removed: []string{}}, nil
}

func since(ctx context.Context, tx *sql.Tx, slug string, cursor int64) (*Delta, error) {
	rows, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c
		WHERE region_slug = ? AND seq > ? ORDER BY seq LIMIT ?`, slug, cursor, PageSize))
	if err != nil || len(rows) == 0 {
		return nil, err
	}
	d := &Delta{Items: []Closure{}, Removed: []string{}, More: len(rows) == PageSize}
	for _, c := range rows {
		if c.State == "active" {
			d.Items = append(d.Items, c)
		} else {
			d.Removed = append(d.Removed, c.ID)
		}
	}
	err = tx.QueryRowContext(ctx, `SELECT seq FROM road_closures WHERE id = ?`, rows[len(rows)-1].ID).Scan(&d.Cursor)
	return d, err
}

const fields = `id, kind, lat, lng, state, updated_at, expires_at,
	(SELECT COUNT(*) FROM road_closure_votes v WHERE v.closure_id = c.id AND v.blocked = 1)`

func readClosures(rows *sql.Rows, err error) ([]Closure, error) {
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Closure{}
	for rows.Next() {
		var c Closure
		if err := rows.Scan(&c.ID, &c.Kind, &c.Lat, &c.Lng, &c.State, &c.UpdatedAt, &c.ExpiresAt, &c.Confirmations); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func nearest(ctx context.Context, tx *sql.Tx, slug, kind string, lat, lng float64, now int64) (string, error) {
	// About 0.001 degrees is 110 m, enough to prefilter MergeRadiusM.
	const d = 0.001
	rows, err := tx.QueryContext(ctx, `SELECT id, lat, lng FROM road_closures
		WHERE region_slug = ? AND kind = ? AND state IN ('pending', 'active') AND expires_at > ?
		  AND lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?`,
		slug, kind, now, lat-d, lat+d, lng-d, lng+d)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	best, bestDist := "", math.Inf(1)
	for rows.Next() {
		var id string
		var cLat, cLng float64
		if err := rows.Scan(&id, &cLat, &cLng); err != nil {
			return "", err
		}
		if dist := geo.Haversine(lat, lng, cLat, cLng); dist <= MergeRadiusM && dist < bestDist {
			best, bestDist = id, dist
		}
	}
	return best, rows.Err()
}

// vote stores one device's vote and moves the closure to its new state.
// Only changes a client can see (shown, extended, removed) get a new seq.
func vote(ctx context.Context, tx *sql.Tx, id, deviceID string, blocked bool, now int64) (*Closure, error) {
	_, err := tx.ExecContext(ctx, `INSERT INTO road_closure_votes (closure_id, device_id, blocked, voted_at)
		VALUES (?, ?, ?, ?) ON CONFLICT(closure_id, device_id)
		DO UPDATE SET blocked = excluded.blocked, voted_at = excluded.voted_at`, id, deviceID, blocked, now)
	if err != nil {
		return nil, err
	}

	var state string
	var created, expires int64
	var confirms, opens int
	var lastBlocked sql.NullInt64
	err = tx.QueryRowContext(ctx, `SELECT state, created_at, expires_at,
		(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 1),
		(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 0),
		(SELECT MAX(voted_at) FROM road_closure_votes WHERE closure_id = ? AND blocked = 1)
		FROM road_closures WHERE id = ?`, id, id, id, id).
		Scan(&state, &created, &expires, &confirms, &opens, &lastBlocked)
	if err != nil {
		return nil, err
	}

	newState, newExpires := state, expires
	switch {
	case opens >= MinConfirm && opens >= confirms:
		newState = "open"
	case state == "active" || confirms >= MinConfirm:
		newState = "active"
		newExpires = lastBlocked.Int64 + int64(ActiveTTL/time.Second)
	default:
		base := created
		if lastBlocked.Valid {
			base = lastBlocked.Int64
		}
		newExpires = base + int64(PendingTTL/time.Second)
	}

	visible := state == "active" || newState == "active"
	if visible && (newState != state || newExpires != expires) {
		_, err = tx.ExecContext(ctx, `UPDATE road_closures SET state = ?, expires_at = ?, updated_at = ?,
			seq = (SELECT COALESCE(MAX(seq), 0) + 1 FROM road_closures) WHERE id = ?`,
			newState, newExpires, now, id)
	} else {
		_, err = tx.ExecContext(ctx, `UPDATE road_closures SET state = ?, expires_at = ?, updated_at = ? WHERE id = ?`,
			newState, newExpires, now, id)
	}
	if err != nil {
		return nil, err
	}
	items, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c WHERE id = ?`, id))
	if err != nil {
		return nil, err
	}
	return &items[0], nil
}

// sweep expires overdue closures and deletes old removed ones, lazily on
// each call, so no background job is needed.
func sweep(ctx context.Context, tx *sql.Tx, slug string, now int64) error {
	_, err := tx.ExecContext(ctx, `UPDATE road_closures SET state = 'expired', updated_at = ?,
		seq = (SELECT COALESCE(MAX(seq), 0) + 1 FROM road_closures)
		WHERE region_slug = ? AND state = 'active' AND expires_at <= ?`, now, slug, now)
	if err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `UPDATE road_closures SET state = 'expired', updated_at = ?
		WHERE region_slug = ? AND state = 'pending' AND expires_at <= ?`, now, slug, now)
	if err != nil {
		return err
	}

	cutoff := now - int64(Retain/time.Second)
	var purged sql.NullInt64
	err = tx.QueryRowContext(ctx, `SELECT MAX(seq) FROM road_closures
		WHERE state IN ('open', 'expired') AND updated_at < ?`, cutoff).Scan(&purged)
	if err != nil || !purged.Valid {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM road_closures
		WHERE state IN ('open', 'expired') AND updated_at < ?`, cutoff); err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO road_closure_meta (key, value) VALUES ('purged_seq', ?)
		ON CONFLICT(key) DO UPDATE SET value = MAX(value, excluded.value)`, purged.Int64)
	return err
}

func newID() string {
	b := make([]byte, 8)
	rand.Read(b)
	return hex.EncodeToString(b)
}
