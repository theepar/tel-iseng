package forum

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"math"
	"sync/atomic"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/seal"
	"github.com/theepar/tel-iseng/backend/internal/textsafe"
)

const (
	MinTitle       = 3
	MaxTitle       = 80
	MaxDescription = 500
	MaxAddress     = 160

	MaxOpenPerDevice = 3
	MaxOpenPerRegion = 200

	EvictIdle = 24 * time.Hour

	MinActivityDeviceAge = time.Hour

	MaxMessagesPerForum = 1000
	MaxMessagesTotal    = 100_000

	IdleClose = 7 * 24 * time.Hour

	ClosedRetain = 30 * 24 * time.Hour

	MessageRetention = 30 * 24 * time.Hour

	RemovalRetain = 3 * 24 * time.Hour

	PageSize = 200

	MaxList = 500

	sweepEvery = 15 * time.Second
)

var (
	ErrRegionNotFound = errors.New("region_not_found")
	ErrNotFound       = errors.New("forum_not_found")
	ErrForbidden      = errors.New("not_forum_owner")
	ErrClosed         = errors.New("forum_closed")
	ErrInvalid        = errors.New("bad_forum")
	ErrOutOfRegion    = errors.New("out_of_region")
	ErrDeviceLimit    = errors.New("too_many_open_forums")
	ErrRegionFull     = errors.New("region_forum_limit")
)

type Forum struct {
	ID           string  `json:"id"`
	Region       string  `json:"region"`
	Title        string  `json:"title"`
	Description  string  `json:"description"`
	Address      string  `json:"address"`
	Lat          float64 `json:"lat"`
	Lng          float64 `json:"lng"`
	Status       string  `json:"status"`
	CreatedAt    int64   `json:"created_at"`
	UpdatedAt    int64   `json:"updated_at"`
	MessageCount int     `json:"message_count"`

	Mine bool `json:"mine"`
}

type Delta struct {
	Cursor  int64    `json:"cursor"`
	Reset   bool     `json:"reset,omitempty"`
	Items   []Forum  `json:"items"`
	Removed []string `json:"removed"`
	More    bool     `json:"more,omitempty"`
}

type NewForum struct {
	Title       string
	Description string
	Address     string
	RequestID   string
	Lat         float64
	Lng         float64
}

type Store struct {
	db      *sql.DB
	regions *region.Store
	seal    *seal.Sealer
	Now     func() time.Time

	MaxMessagesPerForum int
	MaxMessagesTotal    int

	lastSweep atomic.Int64
	recent    recentTexts
}

func NewStore(db *sql.DB, regions *region.Store, sealer *seal.Sealer) *Store {
	return &Store{
		db: db, regions: regions, seal: sealer, Now: time.Now,
		MaxMessagesPerForum: MaxMessagesPerForum, MaxMessagesTotal: MaxMessagesTotal,
	}
}

const seqExpr = `(SELECT MAX(COALESCE((SELECT MAX(seq) FROM forums), 0),
	COALESCE((SELECT value FROM forum_meta WHERE key = 'purged_seq'), 0)) + 1)`

const forumFields = `f.id, f.region_slug, f.title, f.description, f.address, f.lat, f.lng,
	f.status, f.created_at, f.updated_at, f.message_count, f.device_id = ?`

func (s *Store) Create(ctx context.Context, slug, deviceID string, in NewForum) (*Forum, error) {
	reg := s.regions.Get(slug)
	if reg == nil {
		return nil, ErrRegionNotFound
	}
	title, err := cleanLine(in.Title, MinTitle, MaxTitle, textsafe.NeedAlnum)
	if err != nil {
		return nil, err
	}
	address, err := cleanLine(in.Address, 0, MaxAddress, textsafe.NeedVisible)
	if err != nil {
		return nil, err
	}
	description, err := cleanDescription(in.Description)
	if err != nil {
		return nil, err
	}
	if in.RequestID != "" && !validID(in.RequestID) {
		return nil, ErrInvalid
	}
	if math.IsNaN(in.Lat) || math.IsNaN(in.Lng) || math.IsInf(in.Lat, 0) || math.IsInf(in.Lng, 0) ||
		!geo.InBBox(reg.Region.BBox, in.Lat, in.Lng) {
		return nil, ErrOutOfRegion
	}
	now := s.Now().Unix()
	if err := s.sweep(ctx, now, true); err != nil {
		return nil, err
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	if in.RequestID != "" {
		var existing string
		err := tx.QueryRowContext(ctx, `SELECT id FROM forums WHERE device_id = ? AND request_id = ?`,
			deviceID, in.RequestID).Scan(&existing)
		if err == nil {
			f, err := readOne(ctx, tx, existing, deviceID)
			if err != nil {
				return nil, err
			}
			return f, tx.Commit()
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
	}

	var mine, inRegion int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM forums WHERE device_id = ? AND status = 'open'`,
		deviceID).Scan(&mine); err != nil {
		return nil, err
	}
	if mine >= MaxOpenPerDevice {
		return nil, ErrDeviceLimit
	}
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM forums WHERE region_slug = ? AND status = 'open'`,
		slug).Scan(&inRegion); err != nil {
		return nil, err
	}
	if inRegion >= MaxOpenPerRegion {
		if err := evictLeastActive(ctx, tx, slug, now); err != nil {
			return nil, err
		}
	}

	id := newID()
	var requestID any
	if in.RequestID != "" {
		requestID = in.RequestID
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO forums
		(id, region_slug, device_id, request_id, title, description, address, lat, lng, status, seq,
		 created_at, updated_at, last_activity_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'open', `+seqExpr+`, ?, ?, ?)`,
		id, slug, deviceID, requestID, title, description, address, in.Lat, in.Lng, now, now, now)
	if err != nil {
		return nil, err
	}
	f, err := readOne(ctx, tx, id, deviceID)
	if err != nil {
		return nil, err
	}
	return f, tx.Commit()
}

func evictLeastActive(ctx context.Context, tx *sql.Tx, slug string, now int64) error {
	var id string
	err := tx.QueryRowContext(ctx, `SELECT id FROM forums WHERE region_slug = ? AND status = 'open' AND last_activity_at <= ?
		ORDER BY last_activity_at, created_at, id LIMIT 1`, slug, now-int64(EvictIdle/time.Second)).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrRegionFull
	}
	if err != nil {
		return err
	}
	return closeForum(ctx, tx, id, now)
}

func (s *Store) Close(ctx context.Context, id, deviceID string) (*Forum, error) {
	now := s.Now().Unix()
	if err := s.sweep(ctx, now, false); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	var owner, status string
	err = tx.QueryRowContext(ctx, `SELECT device_id, status FROM forums WHERE id = ?`, id).Scan(&owner, &status)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	if owner != deviceID {
		return nil, ErrForbidden
	}
	if status == "open" {
		if err := closeForum(ctx, tx, id, now); err != nil {
			return nil, err
		}
	}
	f, err := readOne(ctx, tx, id, deviceID)
	if err != nil {
		return nil, err
	}
	return f, tx.Commit()
}

func (s *Store) Changes(ctx context.Context, slug string, cursor int64, device string) (*Delta, error) {
	if s.regions.Get(slug) == nil {
		return nil, ErrRegionNotFound
	}
	now := s.Now().Unix()
	if err := s.sweep(ctx, now, false); err != nil {
		return nil, err
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	var purged, top int64
	tx.QueryRowContext(ctx, `SELECT value FROM forum_meta WHERE key = 'purged_seq'`).Scan(&purged)
	if err := tx.QueryRowContext(ctx, `SELECT COALESCE(MAX(seq), 0) FROM forums`).Scan(&top); err != nil {
		return nil, err
	}
	top = max(top, purged)

	var d *Delta
	if cursor <= 0 || cursor < purged || cursor > top {
		d, err = fullList(ctx, tx, slug, top, device)
	} else {
		d, err = since(ctx, tx, slug, cursor, device)
	}
	if err != nil {
		return nil, err
	}
	return d, tx.Commit()
}

func fullList(ctx context.Context, tx *sql.Tx, slug string, top int64, device string) (*Delta, error) {
	items, err := readForums(tx.QueryContext(ctx, `SELECT `+forumFields+` FROM forums f
		WHERE f.region_slug = ? AND f.status = 'open' ORDER BY f.seq LIMIT ?`, device, slug, MaxList))
	if err != nil {
		return nil, err
	}
	if len(items) == 0 && top == 0 {
		return nil, nil
	}
	return &Delta{Cursor: top, Reset: true, Items: items, Removed: []string{}}, nil
}

func since(ctx context.Context, tx *sql.Tx, slug string, cursor int64, device string) (*Delta, error) {
	rows, err := tx.QueryContext(ctx, `SELECT `+forumFields+`, f.seq FROM forums f
		WHERE f.region_slug = ? AND f.seq > ? ORDER BY f.seq LIMIT ?`, device, slug, cursor, PageSize)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	d := &Delta{Items: []Forum{}, Removed: []string{}}
	n := 0
	for rows.Next() {
		var f Forum
		var seq int64
		if err := rows.Scan(&f.ID, &f.Region, &f.Title, &f.Description, &f.Address, &f.Lat, &f.Lng,
			&f.Status, &f.CreatedAt, &f.UpdatedAt, &f.MessageCount, &f.Mine, &seq); err != nil {
			return nil, err
		}
		n++
		d.Cursor = seq
		if f.Status == "open" {
			d.Items = append(d.Items, f)
		} else {
			d.Removed = append(d.Removed, f.ID)
		}
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, nil
	}
	d.More = n == PageSize
	return d, nil
}

func readForums(rows *sql.Rows, err error) ([]Forum, error) {
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Forum{}
	for rows.Next() {
		var f Forum
		if err := rows.Scan(&f.ID, &f.Region, &f.Title, &f.Description, &f.Address, &f.Lat, &f.Lng,
			&f.Status, &f.CreatedAt, &f.UpdatedAt, &f.MessageCount, &f.Mine); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

type querier interface {
	QueryContext(ctx context.Context, query string, args ...any) (*sql.Rows, error)
}

func readOne(ctx context.Context, q querier, id, device string) (*Forum, error) {
	items, err := readForums(q.QueryContext(ctx, `SELECT `+forumFields+` FROM forums f WHERE f.id = ?`, device, id))
	if err != nil {
		return nil, err
	}
	if len(items) == 0 {
		return nil, ErrNotFound
	}
	return &items[0], nil
}

func closeForum(ctx context.Context, tx *sql.Tx, id string, now int64) error {
	_, err := tx.ExecContext(ctx, `UPDATE forums SET status = 'closed', closed_at = ?, updated_at = ?,
		seq = `+seqExpr+` WHERE id = ? AND status = 'open'`, now, now, id)
	return err
}

func (s *Store) sweep(ctx context.Context, now int64, force bool) error {
	if last := s.lastSweep.Load(); !force && now >= last && now-last < int64(sweepEvery/time.Second) {
		return nil
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := sweepTx(ctx, tx, now, s.MaxMessagesTotal); err != nil {
		return err
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	s.lastSweep.Store(now)
	return nil
}

func sweepTx(ctx context.Context, tx *sql.Tx, now int64, maxTotal int) error {
	rows, err := tx.QueryContext(ctx, `SELECT id FROM forums WHERE status = 'open' AND last_activity_at <= ?`,
		now-int64(IdleClose/time.Second))
	if err != nil {
		return err
	}
	var idle []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		idle = append(idle, id)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, id := range idle {
		if err := closeForum(ctx, tx, id, now); err != nil {
			return err
		}
	}

	removalCutoff := now - int64(RemovalRetain/time.Second)
	var purged sql.NullInt64
	if err := tx.QueryRowContext(ctx, `SELECT MAX(seq) FROM forums
		WHERE status = 'closed' AND seq > 0 AND closed_at <= ?`, removalCutoff).Scan(&purged); err != nil {
		return err
	}
	if purged.Valid {
		if _, err := tx.ExecContext(ctx, `INSERT INTO forum_meta (key, value) VALUES ('purged_seq', ?)
			ON CONFLICT(key) DO UPDATE SET value = MAX(value, excluded.value)`, purged.Int64); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE forums SET seq = 0
			WHERE status = 'closed' AND seq > 0 AND closed_at <= ?`, removalCutoff); err != nil {
			return err
		}
	}

	if _, err := tx.ExecContext(ctx, `DELETE FROM forums WHERE status = 'closed' AND closed_at <= ?`,
		now-int64(ClosedRetain/time.Second)); err != nil {
		return err
	}

	cutoff := now - int64(MessageRetention/time.Second)
	if _, err := tx.ExecContext(ctx, `UPDATE forums SET message_count =
		(SELECT COUNT(*) FROM forum_messages m WHERE m.forum_id = forums.id AND m.created_at > ?)
		WHERE id IN (SELECT DISTINCT forum_id FROM forum_messages WHERE created_at <= ?)`, cutoff, cutoff); err != nil {
		return err
	}
	if _, err = tx.ExecContext(ctx, `DELETE FROM forum_messages WHERE created_at <= ?`, cutoff); err != nil {
		return err
	}
	return capTotalMessages(ctx, tx, maxTotal)
}

func capTotalMessages(ctx context.Context, tx *sql.Tx, maxTotal int) error {
	if maxTotal <= 0 {
		return nil
	}
	var edge int64
	err := tx.QueryRowContext(ctx, `SELECT id FROM forum_messages ORDER BY id DESC LIMIT 1 OFFSET ?`, maxTotal).Scan(&edge)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE forums SET message_count =
		(SELECT COUNT(*) FROM forum_messages m WHERE m.forum_id = forums.id AND m.id > ?)
		WHERE id IN (SELECT DISTINCT forum_id FROM forum_messages WHERE id <= ?)`, edge, edge); err != nil {
		return err
	}
	_, err = tx.ExecContext(ctx, `DELETE FROM forum_messages WHERE id <= ?`, edge)
	return err
}

func newID() string {
	b := make([]byte, 8)
	rand.Read(b)
	return hex.EncodeToString(b)
}

func validID(id string) bool {
	if len(id) < 8 || len(id) > 64 {
		return false
	}
	for _, r := range id {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

func unsafeRune(r rune, allowNewline bool) bool { return textsafe.UnsafeRune(r, allowNewline) }

func cleanLine(s string, min, max int, need textsafe.Need) (string, error) {
	out, err := textsafe.Line(s, min, max, need)
	if err != nil {
		return "", ErrInvalid
	}
	return out, nil
}

func cleanDescription(s string) (string, error) {
	out, err := textsafe.Block(s, MaxDescription, textsafe.NeedVisible)
	if err != nil {
		return "", ErrInvalid
	}
	return out, nil
}
