package community

import (
	"context"
	"crypto/rand"
	"database/sql"
	"errors"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

var (
	ErrNotFound = errors.New("not_found")
	ErrInvalid  = errors.New("invalid_shelter")
	uuidPattern = regexp.MustCompile(`^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$`)
)

type Store struct {
	db      *sql.DB
	regions *region.Store
	// Now is the clock for SOS summaries. Tests replace it.
	Now func() time.Time
}

func NewStore(db *sql.DB, regions *region.Store) *Store {
	return &Store{db: db, regions: regions, Now: time.Now}
}

const shelterFields = `id, region_slug, name, kind, address, latitude, longitude,
	capacity, description, needs, state, updated_at`

type scanner interface {
	Scan(...any) error
}

func readShelter(row scanner) (Shelter, error) {
	var s Shelter
	err := row.Scan(&s.ID, &s.RegionSlug, &s.Name, &s.Kind, &s.Address, &s.Lat, &s.Lng,
		&s.Capacity, &s.Description, &s.Needs, &s.State, &s.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return s, ErrNotFound
	}
	return s, err
}

func readShelters(rows *sql.Rows, err error) ([]Shelter, error) {
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []Shelter{}
	for rows.Next() {
		shelter, err := readShelter(rows)
		if err != nil {
			return nil, err
		}
		items = append(items, shelter)
	}
	return items, rows.Err()
}

func requireMember(ctx context.Context, tx *sql.Tx, groupID, deviceID string) error {
	var member int
	err := tx.QueryRowContext(ctx, `SELECT 1 FROM group_members WHERE group_id = ? AND device_id = ?`,
		groupID, deviceID).Scan(&member)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	return err
}

func (d *Details) normalize() bool {
	d.Description = strings.TrimSpace(d.Description)
	d.Needs = strings.TrimSpace(d.Needs)
	return d.Capacity >= 0 && utf8.RuneCountInString(d.Description) <= 1000 && utf8.RuneCountInString(d.Needs) <= 500
}

func (s *Store) Submit(ctx context.Context, groupID, deviceID string, p Proposal) (Shelter, error) {
	p.Name = strings.Join(strings.Fields(p.Name), " ")
	p.Address = strings.TrimSpace(p.Address)
	p.RequestID = strings.ToLower(p.RequestID)
	pack := s.regions.Get(p.RegionSlug)
	if !p.Details.normalize() || !uuidPattern.MatchString(p.RequestID) ||
		p.Name == "" || utf8.RuneCountInString(p.Name) > 100 || utf8.RuneCountInString(p.Address) > 250 ||
		(p.Kind != "posko" && p.Kind != "assembly_point") ||
		pack == nil || p.Lat == nil || p.Lng == nil || !geo.InBBox(pack.Region.BBox, *p.Lat, *p.Lng) {
		return Shelter{}, ErrInvalid
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return Shelter{}, err
	}
	defer tx.Rollback()
	if err := requireMember(ctx, tx, groupID, deviceID); err != nil {
		return Shelter{}, err
	}
	id := "community-" + strings.ToLower(rand.Text())
	if _, err := tx.ExecContext(ctx, `INSERT INTO community_shelters
		(id, group_id, request_id, region_slug, name, kind, address, latitude, longitude, capacity, description, needs, state, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?)
		ON CONFLICT (group_id, request_id) DO NOTHING`,
		id, groupID, p.RequestID, p.RegionSlug, p.Name, p.Kind, p.Address, *p.Lat, *p.Lng,
		p.Capacity, p.Description, p.Needs, time.Now().Unix()); err != nil {
		return Shelter{}, err
	}
	item, err := readShelter(tx.QueryRowContext(ctx, `SELECT `+shelterFields+
		` FROM community_shelters WHERE group_id = ? AND request_id = ?`, groupID, p.RequestID))
	if err != nil {
		return Shelter{}, err
	}
	return item, tx.Commit()
}

func (s *Store) GroupShelters(ctx context.Context, groupID, deviceID string) ([]Shelter, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if err := requireMember(ctx, tx, groupID, deviceID); err != nil {
		return nil, err
	}
	items, err := readShelters(tx.QueryContext(ctx, `SELECT `+shelterFields+
		` FROM community_shelters WHERE group_id = ? ORDER BY updated_at DESC, id`, groupID))
	if err != nil {
		return nil, err
	}
	return items, tx.Commit()
}

func (s *Store) Update(ctx context.Context, groupID, deviceID, id string, d Details) (Shelter, error) {
	if !d.normalize() {
		return Shelter{}, ErrInvalid
	}
	return readShelter(s.db.QueryRowContext(ctx, `UPDATE community_shelters
		SET description = ?, needs = ?, capacity = ?, updated_at = ?
		WHERE id = ? AND group_id = ? AND state != 'archived'
		AND EXISTS (SELECT 1 FROM group_members WHERE group_id = ? AND device_id = ?)
		RETURNING `+shelterFields,
		d.Description, d.Needs, d.Capacity, time.Now().Unix(), id, groupID, groupID, deviceID))
}

func (s *Store) Archive(ctx context.Context, groupID, deviceID, id string) (Shelter, error) {
	return readShelter(s.db.QueryRowContext(ctx, `UPDATE community_shelters
		SET state = 'archived', updated_at = CASE WHEN state = 'archived' THEN updated_at ELSE ? END
		WHERE id = ? AND group_id = ?
		AND EXISTS (SELECT 1 FROM group_members WHERE group_id = ? AND device_id = ?)
		RETURNING `+shelterFields, time.Now().Unix(), id, groupID, groupID, deviceID))
}

func (s *Store) Pending(ctx context.Context) ([]Shelter, error) {
	return readShelters(s.db.QueryContext(ctx, `SELECT `+shelterFields+
		` FROM community_shelters WHERE state = 'pending' ORDER BY updated_at, id`))
}

func (s *Store) Publish(ctx context.Context, id string) (Shelter, error) {
	return readShelter(s.db.QueryRowContext(ctx, `UPDATE community_shelters
		SET state = 'published', updated_at = CASE WHEN state = 'published' THEN updated_at ELSE ? END
		WHERE id = ? AND state IN ('pending', 'published') RETURNING `+shelterFields, time.Now().Unix(), id))
}

func (s *Store) published(ctx context.Context, slug string) ([]Shelter, error) {
	return readShelters(s.db.QueryContext(ctx, `SELECT `+shelterFields+
		` FROM community_shelters WHERE region_slug = ? AND state = 'published' ORDER BY id`, slug))
}
