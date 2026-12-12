package forum

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

const (
	MaxMessagesPerForum = 1000
	MaxMessagesTotal    = 100_000

	ClosedRetain     = 30 * 24 * time.Hour
	MessageRetention = 30 * 24 * time.Hour
	RemovalRetain    = 3 * 24 * time.Hour

	PageSize = 200
	MaxList  = 500

	SyncEvery = 5 * time.Second

	sweepEvery = 15 * time.Second
)

var (
	ErrRegionNotFound = errors.New("region_not_found")
	ErrNotFound       = errors.New("forum_not_found")
	ErrClosed         = errors.New("forum_closed")
)

type Forum struct {
	ID           string  `json:"id"`
	Region       string  `json:"region"`
	PoskoID      string  `json:"posko_id"`
	Name         string  `json:"name"`
	Address      string  `json:"address"`
	Description  string  `json:"description"`
	Needs        string  `json:"needs"`
	Lat          float64 `json:"lat"`
	Lng          float64 `json:"lng"`
	Status       string  `json:"status"`
	CreatedAt    int64   `json:"created_at"`
	UpdatedAt    int64   `json:"updated_at"`
	MessageCount int     `json:"message_count"`
}

type Delta struct {
	Cursor  int64    `json:"cursor"`
	Reset   bool     `json:"reset,omitempty"`
	Items   []Forum  `json:"items"`
	Removed []string `json:"removed"`
	More    bool     `json:"more,omitempty"`
}

type Posko struct {
	ID          string
	Name        string
	Address     string
	Description string
	Needs       string
	Lat         float64
	Lng         float64
}

type Source func(ctx context.Context, slug string) ([]Posko, error)

type Store struct {
	db      *sql.DB
	regions *region.Store
	source  Source
	Now     func() time.Time

	MaxMessagesPerForum int
	MaxMessagesTotal    int

	lastSweep atomic.Int64
	recent    recentTexts
	hub       hub

	mu     sync.Mutex
	synced map[string]time.Time
}

func NewStore(db *sql.DB, regions *region.Store, source Source) *Store {
	return &Store{
		db: db, regions: regions, source: source, Now: time.Now,
		MaxMessagesPerForum: MaxMessagesPerForum, MaxMessagesTotal: MaxMessagesTotal,
		synced: map[string]time.Time{},
	}
}

func ForumID(slug, poskoID string) string { return slug + ":" + poskoID }

func regionOf(forumID string) string {
	slug, _, _ := strings.Cut(forumID, ":")
	return slug
}

const seqExpr = `(SELECT MAX(COALESCE((SELECT MAX(seq) FROM forums), 0),
	COALESCE((SELECT value FROM forum_meta WHERE key = 'purged_seq'), 0)) + 1)`

const forumFields = `f.id, f.region_slug, f.posko_id, f.name, f.address, f.description, f.needs, f.lat, f.lng,
	f.status, f.created_at, f.updated_at, f.message_count`

func scanForum(row interface{ Scan(...any) error }, extra ...any) (Forum, error) {
	var f Forum
	dest := append([]any{&f.ID, &f.Region, &f.PoskoID, &f.Name, &f.Address, &f.Description, &f.Needs, &f.Lat, &f.Lng,
		&f.Status, &f.CreatedAt, &f.UpdatedAt, &f.MessageCount}, extra...)
	return f, row.Scan(dest...)
}

func (s *Store) syncRegion(ctx context.Context, slug string) error {
	if s.source == nil || s.regions.Get(slug) == nil {
		return nil
	}
	nowT := s.Now()
	s.mu.Lock()
	if last, ok := s.synced[slug]; ok && nowT.Sub(last) >= 0 && nowT.Sub(last) < SyncEvery {
		s.mu.Unlock()
		return nil
	}
	s.synced[slug] = nowT
	s.mu.Unlock()

	poskos, err := s.source(ctx, slug)
	if err != nil {
		s.mu.Lock()
		delete(s.synced, slug)
		s.mu.Unlock()
		return err
	}
	now := nowT.Unix()

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	rows, err := tx.QueryContext(ctx, `SELECT `+forumFields+` FROM forums f WHERE f.region_slug = ?`, slug)
	if err != nil {
		return err
	}
	existing := map[string]Forum{}
	for rows.Next() {
		f, err := scanForum(rows)
		if err != nil {
			rows.Close()
			return err
		}
		existing[f.ID] = f
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}

	live := make(map[string]struct{}, len(poskos))
	for _, p := range poskos {
		id := ForumID(slug, p.ID)
		live[id] = struct{}{}
		cur, found := existing[id]
		switch {
		case !found:
			_, err = tx.ExecContext(ctx, `INSERT INTO forums
				(id, region_slug, posko_id, name, address, description, needs, lat, lng, status, seq, created_at, updated_at)
				VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'open', `+seqExpr+`, ?, ?)`,
				id, slug, p.ID, p.Name, p.Address, p.Description, p.Needs, p.Lat, p.Lng, now, now)
		case cur.Status == "closed" || cur.Name != p.Name || cur.Address != p.Address ||
			cur.Description != p.Description || cur.Needs != p.Needs || cur.Lat != p.Lat || cur.Lng != p.Lng:
			_, err = tx.ExecContext(ctx, `UPDATE forums SET name = ?, address = ?, description = ?, needs = ?,
				lat = ?, lng = ?, status = 'open', closed_at = NULL, updated_at = ?, seq = `+seqExpr+` WHERE id = ?`,
				p.Name, p.Address, p.Description, p.Needs, p.Lat, p.Lng, now, id)
		}
		if err != nil {
			return err
		}
	}
	for id, f := range existing {
		if _, ok := live[id]; ok || f.Status != "open" {
			continue
		}
		if err := closeForum(ctx, tx, id, now); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) Changes(ctx context.Context, slug string, cursor int64) (*Delta, error) {
	if s.regions.Get(slug) == nil {
		return nil, ErrRegionNotFound
	}
	if err := s.syncRegion(ctx, slug); err != nil {
		return nil, err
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
	rows, err := tx.QueryContext(ctx, `SELECT `+forumFields+` FROM forums f
		WHERE f.region_slug = ? AND f.status = 'open' ORDER BY f.seq LIMIT ?`, slug, MaxList)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Forum{}
	for rows.Next() {
		f, err := scanForum(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, f)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(items) == 0 && top == 0 {
		return nil, nil
	}
	return &Delta{Cursor: top, Reset: true, Items: items, Removed: []string{}}, nil
}

func since(ctx context.Context, tx *sql.Tx, slug string, cursor int64) (*Delta, error) {
	rows, err := tx.QueryContext(ctx, `SELECT `+forumFields+`, f.seq FROM forums f
		WHERE f.region_slug = ? AND f.seq > ? ORDER BY f.seq LIMIT ?`, slug, cursor, PageSize)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	d := &Delta{Items: []Forum{}, Removed: []string{}}
	n := 0
	for rows.Next() {
		var seq int64
		f, err := scanForum(rows, &seq)
		if err != nil {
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
	if _, err := tx.ExecContext(ctx, `DELETE FROM forum_messages WHERE created_at <= ?`, cutoff); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM forum_presence WHERE updated_at <= ?`,
		now-int64(PresenceRetention/time.Second)); err != nil {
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
