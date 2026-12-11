package magma

import (
	"context"
	"database/sql"
	"errors"
	"time"
)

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

func (e *Entry) Fresh(now time.Time) bool {
	return now.Before(e.FreshUntil)
}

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

func (c *Cache) Put(ctx context.Context, key string, value []byte, freshUntil, expiresAt time.Time) error {
	_, err := c.db.ExecContext(ctx,
		`INSERT INTO magma_cache (key, value, updated_at, fresh_until, expires_at) VALUES (?, ?, ?, ?, ?)
		 ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at,
		   fresh_until = excluded.fresh_until, expires_at = excluded.expires_at`,
		key, value, c.Now().Unix(), freshUntil.Unix(), expiresAt.Unix())
	return err
}

func (c *Cache) reserve(ctx context.Context, key string, interval time.Duration) (bool, error) {
	now := c.Now()
	until := roundUpSecond(now.Add(interval))
	result, err := c.db.ExecContext(ctx,
		`INSERT INTO magma_cache (key, value, updated_at, fresh_until, expires_at) VALUES (?, '{}', ?, ?, ?)
		 ON CONFLICT(key) DO UPDATE SET updated_at = excluded.updated_at,
		   fresh_until = excluded.fresh_until, expires_at = excluded.expires_at
		 WHERE magma_cache.fresh_until <= excluded.updated_at`,
		key, now.Unix(), until, until)
	if err != nil {
		return false, err
	}
	count, err := result.RowsAffected()
	return count == 1, err
}

func (c *Cache) extend(ctx context.Context, key string, until time.Time) error {
	end := roundUpSecond(until)
	_, err := c.db.ExecContext(ctx,
		`INSERT INTO magma_cache (key, value, updated_at, fresh_until, expires_at) VALUES (?, '{}', ?, ?, ?)
		 ON CONFLICT(key) DO UPDATE SET updated_at = excluded.updated_at,
		   fresh_until = excluded.fresh_until, expires_at = excluded.expires_at
		 WHERE magma_cache.fresh_until < excluded.fresh_until`,
		key, c.Now().Unix(), end, end)
	return err
}

func roundUpSecond(t time.Time) int64 {
	return t.Add(time.Second - time.Nanosecond).Unix()
}

func (c *Cache) Delete(ctx context.Context, key string) error {
	_, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE key = ?`, key)
	return err
}

func (c *Cache) PurgeExpired(ctx context.Context) (int64, error) {
	res, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE expires_at <= ?`, c.Now().Unix())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func (c *Cache) PurgeData(ctx context.Context) (int64, error) {
	res, err := c.db.ExecContext(ctx, `DELETE FROM magma_cache WHERE key NOT IN (?, ?, ?, ?, ?)`,
		keyToken, keyLoginBlock, keyDataSlot, keyDataBlock, keyStatusAttempt)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}
