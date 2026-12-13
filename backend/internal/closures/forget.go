package closures

import (
	"context"
	"database/sql"
)

func (s *Store) Forget(ctx context.Context, tx *sql.Tx, deviceID string) error {
	ids, err := votedBy(ctx, tx, deviceID)
	if err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM road_closure_votes WHERE device_id = ?`, deviceID); err != nil {
		return err
	}
	now := s.Now().Unix()
	for _, id := range ids {
		var confirms, opens int
		if err := tx.QueryRowContext(ctx, `SELECT
			(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 1),
			(SELECT COUNT(*) FROM road_closure_votes WHERE closure_id = ? AND blocked = 0)`, id, id).
			Scan(&confirms, &opens); err != nil {
			return err
		}
		state := stateFor(confirms, opens)
		if confirms == 0 {
			state = "expired"
		}
		if _, err := tx.ExecContext(ctx, `UPDATE road_closures SET state = ?, updated_at = ?, seq = `+nextSeq+`
			WHERE id = ?`, state, now, id); err != nil {
			return err
		}
	}
	return nil
}

func votedBy(ctx context.Context, tx *sql.Tx, deviceID string) ([]string, error) {
	rows, err := tx.QueryContext(ctx, `SELECT c.id FROM road_closures c
		JOIN road_closure_votes v ON v.closure_id = c.id
		WHERE v.device_id = ? AND c.state IN ('pending', 'active') ORDER BY c.seq`, deviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}
