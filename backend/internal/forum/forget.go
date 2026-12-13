package forum

import (
	"context"
	"database/sql"
)

const DeletedName = "Akun dihapus"

type Forgotten map[string][]int64

func (s *Store) Forget(ctx context.Context, tx *sql.Tx, deviceID string) (Forgotten, error) {
	renamed, err := rename(ctx, tx, deviceID, DeletedName)
	if err != nil {
		return nil, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE forum_messages SET device_id = '', client_id = 'deleted-' || id
		WHERE device_id = ?`, deviceID); err != nil {
		return nil, err
	}
	_, err = tx.ExecContext(ctx, `DELETE FROM forum_presence WHERE device_id = ?`, deviceID)
	return renamed, err
}

func (s *Store) AnnounceForgotten(renamed Forgotten) {
	s.announceRename(DeletedName, renamed)
}
