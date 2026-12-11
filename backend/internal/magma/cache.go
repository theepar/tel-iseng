package magma

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

// Cache stores MAGMA-derived data in SQLite. Every row has a hard expiry so
// PVMBG data never outlives the NDA retention limit.
type Cache struct {
	db  *sql.DB
	Now func() time.Time
}

func NewCache(db *sql.DB) *Cache {
	return &Cache{db: db, Now: time.Now}
}

type Entry struct {
	Value      []byte
	UpdatedAt  time.Time
	FreshUntil time.Time
	ExpiresAt  time.Time
}

// Fresh reports whether the entry can be served without refetching.
func (e *Entry) Fresh(now time.Time) bool {
	return now.Before(e.FreshUntil)
}

// Get returns the entry, or nil when missing or past its hard expiry.
func (c *Cache) Get(ctx context.Context, key string) (*Entry, error) {
	var e Entry
	var updated, fresh, expires int64
	err := c.db.QueryRowContext(ctx,
		`SELECT value, updated_at, fresh_until, expires_at FROM magma_cache WHERE key = ?`, key).
		Scan(&e.Value, &updated, &fresh, &expires)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	e.UpdatedAt, e.FreshUntil, e.ExpiresAt = time.Unix(updated, 0), time.Unix(fresh, 0), time.Unix(expires, 0)
	if !c.Now().Before(e.ExpiresAt) {
		return nil, nil
	}
	return &e, nil
}

// Put stores value, fresh until freshUntil and deleted after expiresAt.
func (c *Cache) Put(ctx context.Context, key string, value []byte, freshUntil, expiresAt time.Time) error {
	_, err := c.db.ExecContext(ctx,
		`INSERT INTO magma_cache (key, value, updated_at, fresh_until, expires_at) VALUES (?, ?, ?, ?, ?)
		 ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at,
		   fresh_until = excluded.fresh_until, expires_at = excluded.expires_at`,
		key, value, c.Now().Unix(), freshUntil.Unix(), expiresAt.Unix())
	return err
}

func (c *Cache) Delete(ctx context.Context, key string) error {
	_, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE key = ?`, key)
	return err
}

// PurgeExpired deletes rows past their hard expiry.
func (c *Cache) PurgeExpired(ctx context.Context) (int64, error) {
	res, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE expires_at <= ?`, c.Now().Unix())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// PurgeData deletes all MAGMA data but keeps the login token and login block,
// so a purge never triggers an extra login (limit: 1 per hour).
func (c *Cache) PurgeData(ctx context.Context) (int64, error) {
	res, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE key NOT IN (?, ?)`, keyToken, keyLoginBlock)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}
