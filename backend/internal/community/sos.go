package community

import (
	"context"
	"errors"
	"strings"
	"time"
)

var (
	ErrSOSRegionConflict = errors.New("sos_region_conflict")
	ErrSOSInvalid        = errors.New("invalid_sos_id")
)

const summaryWindow = 24 * time.Hour

func (s *Store) RecordSOS(ctx context.Context, slug, id string) error {
	id = strings.ToLower(id)
	if !uuidPattern.MatchString(id) {
		return ErrSOSInvalid
	}
	if s.regions.Get(slug) == nil {
		return ErrNotFound
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	now := time.Now()
	if _, err := tx.ExecContext(ctx, `DELETE FROM sos_online_summaries WHERE received_at < ?`,
		now.Add(-7*summaryWindow).Unix()); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO sos_online_summaries (id, region_slug, received_at)
		VALUES (?, ?, ?) ON CONFLICT (id) DO NOTHING`, id, slug, now.Unix()); err != nil {
		return err
	}
	var recordedSlug string
	if err := tx.QueryRowContext(ctx, `SELECT region_slug FROM sos_online_summaries WHERE id = ?`, id).
		Scan(&recordedSlug); err != nil {
		return err
	}
	if recordedSlug != slug {
		return ErrSOSRegionConflict
	}
	return tx.Commit()
}

func (s *Store) CountSOS(ctx context.Context, slug string) (int, error) {
	if s.regions.Get(slug) == nil {
		return 0, ErrNotFound
	}
	var count int
	err := s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM sos_online_summaries
		WHERE region_slug = ? AND received_at >= ?`, slug, time.Now().Add(-summaryWindow).Unix()).Scan(&count)
	return count, err
}
