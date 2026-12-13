package forum

import (
	"context"
	"database/sql"
	"errors"
	"math"
	"slices"
	"time"
)

const (
	PresenceRetention = 6 * time.Hour
	MaxMembers        = 200
)

type Member struct {
	Name      string   `json:"name"`
	Tag       string   `json:"tag"`
	Mine      bool     `json:"mine"`
	LastSeen  int64    `json:"last_seen"`
	Lat       *float64 `json:"lat,omitempty"`
	Lng       *float64 `json:"lng,omitempty"`
	LocatedAt int64    `json:"located_at,omitempty"`
}

type Members struct {
	Items           []Member `json:"items"`
	LocationsHidden bool     `json:"locations_hidden"`
}

func (s *Store) SetPresence(ctx context.Context, deviceID, forumID, displayName string, lat, lng float64) error {
	if math.IsNaN(lat) || math.IsNaN(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180 || (lat == 0 && lng == 0) {
		return ErrBadMessage
	}
	name, err := cleanName(displayName)
	if err != nil {
		return err
	}
	if name == "" {
		name = defaultDisplayName(deviceID)
	}
	status, err := s.forumStatus(ctx, forumID)
	if err != nil {
		return err
	}
	if status != "open" {
		return ErrClosed
	}
	_, err = s.db.ExecContext(ctx, `INSERT INTO forum_presence (forum_id, device_id, name, lat, lng, updated_at, first_at)
		VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(forum_id, device_id)
		DO UPDATE SET name = excluded.name, lat = excluded.lat, lng = excluded.lng, updated_at = excluded.updated_at`,
		forumID, deviceID, name, lat, lng, s.Now().Unix(), s.Now().Unix())
	return err
}

func (s *Store) ClearPresence(ctx context.Context, deviceID, forumID string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM forum_presence WHERE forum_id = ? AND device_id = ?`, forumID, deviceID)
	return err
}

func (s *Store) forumStatus(ctx context.Context, forumID string) (string, error) {
	if err := s.syncRegion(ctx, regionOf(forumID)); err != nil {
		return "", err
	}
	var status string
	err := s.db.QueryRowContext(ctx, `SELECT status FROM forums WHERE id = ?
		AND NOT (status = 'closed' AND closed_at <= ?)`, forumID, s.Now().Unix()-int64(ClosedRetain/time.Second)).Scan(&status)
	if errors.Is(err, sql.ErrNoRows) {
		return "", ErrNotFound
	}
	return status, err
}

func (s *Store) Members(ctx context.Context, deviceID, forumID string) (*Members, error) {
	status, err := s.forumStatus(ctx, forumID)
	if err != nil {
		return nil, err
	}
	now := s.Now().Unix()
	found := map[string]*Member{}

	posted, err := s.db.QueryContext(ctx, `SELECT device_id, name, MAX(created_at) FROM forum_messages
		WHERE forum_id = ? AND created_at > ? AND device_id <> '' GROUP BY device_id`, forumID, now-int64(MessageRetention/time.Second))
	if err != nil {
		return nil, err
	}
	defer posted.Close()
	for posted.Next() {
		var device string
		m := &Member{}
		if err := posted.Scan(&device, &m.Name, &m.LastSeen); err != nil {
			return nil, err
		}
		found[device] = m
	}
	if err := posted.Err(); err != nil {
		return nil, err
	}
	posted.Close()

	here, err := s.db.QueryContext(ctx, `SELECT device_id, name, lat, lng, updated_at FROM forum_presence
		WHERE forum_id = ? AND updated_at > ?`, forumID, now-int64(PresenceRetention/time.Second))
	if err != nil {
		return nil, err
	}
	defer here.Close()
	for here.Next() {
		var device, name string
		var lat, lng float64
		var at int64
		if err := here.Scan(&device, &name, &lat, &lng, &at); err != nil {
			return nil, err
		}
		m := found[device]
		if m == nil {
			m = &Member{}
			found[device] = m
		}
		if at >= m.LastSeen {
			m.Name, m.LastSeen = name, at
		}
		m.Lat, m.Lng, m.LocatedAt = &lat, &lng, at
	}
	if err := here.Err(); err != nil {
		return nil, err
	}

	_, joined := found[deviceID]
	out := &Members{Items: []Member{}, LocationsHidden: !joined || status != "open"}
	for device, m := range found {
		m.Tag = Tag(device)
		m.Mine = device == deviceID
		if out.LocationsHidden {
			m.Lat, m.Lng, m.LocatedAt = nil, nil, 0
		}
		out.Items = append(out.Items, *m)
	}
	slices.SortFunc(out.Items, func(a, b Member) int {
		switch {
		case a.Mine != b.Mine:
			if a.Mine {
				return -1
			}
			return 1
		case a.LastSeen != b.LastSeen:
			if a.LastSeen > b.LastSeen {
				return -1
			}
			return 1
		}
		return 0
	})
	if len(out.Items) > MaxMembers {
		out.Items = out.Items[:MaxMembers]
	}
	return out, nil
}
