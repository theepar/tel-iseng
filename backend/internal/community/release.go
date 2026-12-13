package community

import (
	"context"
	"database/sql"
	"errors"
)

type Release struct {
	Transferred int
	Closed      int
	Regions     []string
}

func (s *Store) Release(ctx context.Context, tx *sql.Tx, deviceID string) (Release, error) {
	var out Release
	owned, err := publishedBy(ctx, tx, deviceID)
	if err != nil {
		return out, err
	}
	now := s.Now().Unix()
	regions := map[string]bool{}
	for _, p := range owned {
		heir, err := heirOf(ctx, tx, deviceID, p)
		if err != nil {
			return out, err
		}
		if !regions[p.region] {
			regions[p.region] = true
			out.Regions = append(out.Regions, p.region)
		}
		if heir == "" {
			out.Closed++
			continue
		}
		if _, err := tx.ExecContext(ctx, `UPDATE poskos SET device_id = ?, inherited_at = ?, updated_at = ?
			WHERE id = ?`, heir, now, now, p.id); err != nil {
			return out, err
		}
		out.Transferred++
	}
	_, err = tx.ExecContext(ctx, `UPDATE poskos SET device_id = 'deleted-' || id,
		updated_at = CASE WHEN state = 'archived' THEN updated_at ELSE ? END, state = 'archived'
		WHERE device_id = ?`, now, deviceID)
	return out, err
}

type ownedPosko struct {
	id, region, requestID, kind string
}

func publishedBy(ctx context.Context, tx *sql.Tx, deviceID string) ([]ownedPosko, error) {
	rows, err := tx.QueryContext(ctx, `SELECT id, region_slug, request_id, kind FROM poskos
		WHERE device_id = ? AND state = 'published' ORDER BY created_at, id`, deviceID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []ownedPosko
	for rows.Next() {
		var p ownedPosko
		if err := rows.Scan(&p.id, &p.region, &p.requestID, &p.kind); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

func heirOf(ctx context.Context, tx *sql.Tx, deviceID string, p ownedPosko) (string, error) {
	if p.kind != "posko" {
		return "", nil
	}
	forumID := p.region + ":" + p.id
	var heir string
	err := tx.QueryRowContext(ctx, `SELECT a.device_id FROM (
			SELECT device_id, created_at AS joined_at FROM forum_messages WHERE forum_id = ?
			UNION ALL
			SELECT device_id, first_at AS joined_at FROM forum_presence WHERE forum_id = ?
		) a JOIN devices d ON d.device_id = a.device_id
		WHERE a.device_id <> ?
		  AND (SELECT COUNT(*) FROM poskos o WHERE o.device_id = a.device_id AND o.state = 'published') < ?
		  AND NOT EXISTS (SELECT 1 FROM poskos o WHERE o.device_id = a.device_id AND o.request_id = ?)
		GROUP BY a.device_id ORDER BY MIN(a.joined_at), a.device_id LIMIT 1`,
		forumID, forumID, deviceID, MaxActivePerDevice, p.requestID).Scan(&heir)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return heir, err
}
