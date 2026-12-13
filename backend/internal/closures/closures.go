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
	ClearVotes = 2

	MergeRadiusM = 50
	TTL          = 24 * time.Hour

	Retain = 3 * 24 * time.Hour

	ConfirmedAt   = 2
	StrongAt      = 5
	RouteMinLevel = 2

	PageSize = 200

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
	Level         int     `json:"level"`
	Confirmations int     `json:"confirmations"`
	Clears        int     `json:"clears"`
	CreatedAt     int64   `json:"created_at"`
	UpdatedAt     int64   `json:"updated_at"`
	ExpiresAt     int64   `json:"expires_at"`
}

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

func Level(confirmations, clears int) int {
	switch net := confirmations - clears; {
	case net >= StrongAt:
		return 3
	case net >= ConfirmedAt:
		return 2
	}
	return 1
}

func stateFor(confirms, opens int) string {
	switch {
	case opens >= ClearVotes && opens >= confirms:
		return "open"
	case Level(confirms, opens) >= RouteMinLevel:
		return "active"
	}
	return "pending"
}

func (s *Store) known(slug string) bool {
	return s.regions.Get(slug) != nil
}

func (s *Store) Report(ctx context.Context, slug, deviceID string, lat, lng float64, kind string) (*Closure, error) {
	if !s.known(slug) {
		return nil, ErrNotFound
	}
	if !slices.Contains(Kinds, kind) || math.IsNaN(lat) || math.IsNaN(lng) || !geo.InIndonesia(lat, lng) {
		return nil, ErrInvalid
	}
	now := s.Now().Unix()

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, now); err != nil {
		return nil, err
	}

	id, err := nearest(ctx, tx, kind, lat, lng, now)
	if err != nil {
		return nil, err
	}
	if id == "" {
		id = newID()
		_, err = tx.ExecContext(ctx, `INSERT INTO road_closures
			(id, region_slug, kind, lat, lng, state, created_at, updated_at, expires_at)
			VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?)`,
			id, slug, kind, lat, lng, now, now, now+int64(TTL/time.Second))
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

func (s *Store) Vote(ctx context.Context, slug, id, deviceID string, blocked bool) (*Closure, error) {
	if !s.known(slug) {
		return nil, ErrNotFound
	}
	now := s.Now().Unix()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, now); err != nil {
		return nil, err
	}
	var state string
	err = tx.QueryRowContext(ctx, `SELECT state FROM road_closures WHERE id = ?`, id).Scan(&state)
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

func (s *Store) Changes(ctx context.Context, slug string, cursor int64) (*Delta, error) {
	if !s.known(slug) {
		return nil, ErrNotFound
	}
	now := s.Now().Unix()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := sweep(ctx, tx, now); err != nil {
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
		d, err = fullList(ctx, tx, top)
	} else {
		d, err = since(ctx, tx, cursor)
	}
	if err != nil {
		return nil, err
	}
	return d, tx.Commit()
}

func (s *Store) ActiveIn(ctx context.Context, bbox [4]float64) ([]Closure, error) {
	return readClosures(s.db.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c
		WHERE state = 'active' AND expires_at > ? AND lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?
		ORDER BY seq DESC LIMIT ?`, s.Now().Unix(), bbox[1], bbox[3], bbox[0], bbox[2], MaxActive))
}

func fullList(ctx context.Context, tx *sql.Tx, top int64) (*Delta, error) {
	items, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c
		WHERE state IN ('pending', 'active') ORDER BY seq DESC LIMIT ?`, MaxActive))
	if err != nil {
		return nil, err
	}
	if len(items) == 0 && top == 0 {
		return nil, nil
	}
	slices.Reverse(items)
	return &Delta{Cursor: top, Reset: true, Items: items, Removed: []string{}}, nil
}

func since(ctx context.Context, tx *sql.Tx, cursor int64) (*Delta, error) {
	rows, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c
		WHERE seq > ? ORDER BY seq LIMIT ?`, cursor, PageSize))
	if err != nil || len(rows) == 0 {
		return nil, err
	}
	d := &Delta{Items: []Closure{}, Removed: []string{}, More: len(rows) == PageSize}
	for _, c := range rows {
		if c.State == "pending" || c.State == "active" {
			d.Items = append(d.Items, c)
		} else {
			d.Removed = append(d.Removed, c.ID)
		}
	}
	err = tx.QueryRowContext(ctx, `SELECT seq FROM road_closures WHERE id = ?`, rows[len(rows)-1].ID).Scan(&d.Cursor)
	return d, err
}

const fields = `id, kind, lat, lng, state, created_at, updated_at, expires_at,
	(SELECT COUNT(*) FROM road_closure_votes v WHERE v.closure_id = c.id AND v.blocked = 1),
	(SELECT COUNT(*) FROM road_closure_votes v WHERE v.closure_id = c.id AND v.blocked = 0)`

const nextSeq = `(MAX(COALESCE((SELECT MAX(seq) FROM road_closures), 0),
	COALESCE((SELECT value FROM road_closure_meta WHERE key = 'purged_seq'), 0)) + 1)`

func readClosures(rows *sql.Rows, err error) ([]Closure, error) {
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Closure{}
	for rows.Next() {
		var c Closure
		if err := rows.Scan(&c.ID, &c.Kind, &c.Lat, &c.Lng, &c.State, &c.CreatedAt, &c.UpdatedAt, &c.ExpiresAt,
			&c.Confirmations, &c.Clears); err != nil {
			return nil, err
		}
		c.Level = Level(c.Confirmations, c.Clears)
		out = append(out, c)
	}
	return out, rows.Err()
}

func nearest(ctx context.Context, tx *sql.Tx, kind string, lat, lng float64, now int64) (string, error) {

	const d = 0.001
	rows, err := tx.QueryContext(ctx, `SELECT id, lat, lng FROM road_closures
		WHERE kind = ? AND state IN ('pending', 'active') AND expires_at > ?
		  AND lat BETWEEN ? AND ? AND lng BETWEEN ? AND ?`,
		kind, now, lat-d, lat+d, lng-d, lng+d)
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

func vote(ctx context.Context, tx *sql.Tx, id, deviceID string, blocked bool, now int64) (*Closure, error) {
	var prev sql.NullBool
	err := tx.QueryRowContext(ctx, `SELECT blocked FROM road_closure_votes WHERE closure_id = ? AND device_id = ?`,
		id, deviceID).Scan(&prev)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	changed := !prev.Valid || prev.Bool != blocked
	if changed {
		_, err = tx.ExecContext(ctx, `INSERT INTO road_closure_votes (closure_id, device_id, blocked, voted_at)
			VALUES (?, ?, ?, ?) ON CONFLICT(closure_id, device_id)
			DO UPDATE SET blocked = excluded.blocked, voted_at = excluded.voted_at`, id, deviceID, blocked, now)
		if err != nil {
			return nil, err
		}
	}

	var state string
	var seq, created, expires int64
	var confirms, opens int
	err = tx.QueryRowContext(ctx, `SELECT state, seq, created_at, expires_at,
		(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 1),
		(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 0)
		FROM road_closures WHERE id = ?`, id, id, id).
		Scan(&state, &seq, &created, &expires, &confirms, &opens)
	if err != nil {
		return nil, err
	}

	newState := stateFor(confirms, opens)
	newExpires := created + int64(TTL/time.Second)

	if changed || seq == 0 || newState != state || newExpires != expires {
		_, err = tx.ExecContext(ctx, `UPDATE road_closures SET state = ?, expires_at = ?, updated_at = ?,
			seq = `+nextSeq+` WHERE id = ?`,
			newState, newExpires, now, id)
		if err != nil {
			return nil, err
		}
	}
	items, err := readClosures(tx.QueryContext(ctx, `SELECT `+fields+` FROM road_closures c WHERE id = ?`, id))
	if err != nil {
		return nil, err
	}
	return &items[0], nil
}

func sweep(ctx context.Context, tx *sql.Tx, now int64) error {
	if err := expire(ctx, tx, now); err != nil {
		return err
	}

	cutoff := now - int64(Retain/time.Second)
	var purged sql.NullInt64
	err := tx.QueryRowContext(ctx, `SELECT MAX(seq) FROM road_closures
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

func expire(ctx context.Context, tx *sql.Tx, now int64) error {
	rows, err := tx.QueryContext(ctx, `SELECT id FROM road_closures
		WHERE state IN ('pending', 'active') AND expires_at <= ? ORDER BY seq`, now)
	if err != nil {
		return err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return err
		}
		ids = append(ids, id)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	for _, id := range ids {
		if _, err := tx.ExecContext(ctx, `UPDATE road_closures SET state = 'expired', updated_at = ?,
			seq = `+nextSeq+` WHERE id = ?`, now, id); err != nil {
			return err
		}
	}
	return nil
}

func newID() string {
	b := make([]byte, 8)
	rand.Read(b)
	return hex.EncodeToString(b)
}
