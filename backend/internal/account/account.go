package account

import (
	"context"
	"database/sql"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/forum"
)

type Store struct {
	DB       *sql.DB
	Poskos   *community.Store
	Forums   *forum.Store
	Closures *closures.Store
}

type Result struct {
	PoskosTransferred int `json:"poskos_transferred"`
	PoskosClosed      int `json:"poskos_closed"`
}

func (s Store) Delete(ctx context.Context, deviceID string) (Result, error) {
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return Result{}, err
	}
	defer tx.Rollback()

	released, err := s.Poskos.Release(ctx, tx, deviceID)
	if err != nil {
		return Result{}, err
	}
	forgotten, err := s.Forums.Forget(ctx, tx, deviceID)
	if err != nil {
		return Result{}, err
	}
	if err := s.Closures.Forget(ctx, tx, deviceID); err != nil {
		return Result{}, err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM devices WHERE device_id = ?`, deviceID); err != nil {
		return Result{}, err
	}
	if err := tx.Commit(); err != nil {
		return Result{}, err
	}

	for _, region := range released.Regions {
		s.Forums.Refresh(region)
	}
	s.Forums.AnnounceForgotten(forgotten)
	return Result{PoskosTransferred: released.Transferred, PoskosClosed: released.Closed}, nil
}
