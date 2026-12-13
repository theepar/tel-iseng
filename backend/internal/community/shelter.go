package community

import (
	"context"
	"crypto/rand"
	"database/sql"
	"errors"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/theepar/tel-iseng/backend/internal/dangerzone"
	"github.com/theepar/tel-iseng/backend/internal/geo"
	"github.com/theepar/tel-iseng/backend/internal/hazard"
	"github.com/theepar/tel-iseng/backend/internal/region"
)

var (
	ErrNotFound          = errors.New("not_found")
	ErrInvalid           = errors.New("invalid_shelter")
	ErrLimit             = errors.New("posko_limit")
	ErrOutsideRegion     = errors.New("out_of_region")
	ErrHazardUnavailable = errors.New("hazard_data_unavailable")
	uuidPattern          = regexp.MustCompile(`^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$`)
)

type Store struct {
	db      *sql.DB
	regions *region.Store

	Now   func() time.Time
	Zones dangerzone.Source
}

func NewStore(db *sql.DB, regions *region.Store) *Store {
	return &Store{db: db, regions: regions, Now: time.Now}
}

const shelterFields = `id, region_slug, name, kind, address, latitude, longitude,
	capacity, description, needs, state, updated_at, COALESCE(inherited_at, 0)`

type scanner interface {
	Scan(...any) error
}

func readShelter(row scanner) (Shelter, error) {
	var s Shelter
	err := row.Scan(&s.ID, &s.RegionSlug, &s.Name, &s.Kind, &s.Address, &s.Lat, &s.Lng,
		&s.Capacity, &s.Description, &s.Needs, &s.State, &s.UpdatedAt, &s.InheritedAt)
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

func (d *Details) normalize() bool {
	d.Description = strings.TrimSpace(d.Description)
	d.Needs = strings.TrimSpace(d.Needs)
	return d.Capacity >= 0 && utf8.RuneCountInString(d.Description) <= 1000 && utf8.RuneCountInString(d.Needs) <= 500
}

type ZoneError struct {
	Hits []hazard.Hit
}

func (e *ZoneError) Error() string { return "inside_hazard_zone" }

const MaxActivePerDevice = 10

func (s *Store) zonesFor(ctx context.Context, pack *region.Pack) []region.HazardZone {
	if s.Zones == nil {
		return pack.HazardZones
	}
	return slices.Concat(pack.HazardZones, s.Zones(ctx))
}

func (s *Store) HazardCheck(ctx context.Context, slug string, lat, lng float64) ([]hazard.Hit, error) {
	pack := s.regions.Get(slug)
	if pack == nil {
		return nil, ErrNotFound
	}
	if !geo.InIndonesia(lat, lng) {
		return nil, ErrOutsideRegion
	}
	hits := hazard.Check(s.zonesFor(ctx, pack), hazard.PoskoKinds, lat, lng)
	mapped := geo.InBBox(pack.Region.BBox, lat, lng) && len(hazard.Rings(pack.HazardZones, hazard.PoskoKinds)) > 0
	if len(hits) == 0 && !mapped {
		return nil, ErrHazardUnavailable
	}
	if hits == nil {
		hits = []hazard.Hit{}
	}
	return hits, nil
}

func (s *Store) Submit(ctx context.Context, deviceID string, p Proposal, confirmHazard bool) (Shelter, error) {
	p.Name = strings.Join(strings.Fields(p.Name), " ")
	p.Address = strings.TrimSpace(p.Address)
	p.RequestID = strings.ToLower(p.RequestID)
	pack := s.regions.Get(p.RegionSlug)
	if !p.Details.normalize() || !uuidPattern.MatchString(p.RequestID) ||
		p.Name == "" || utf8.RuneCountInString(p.Name) > 100 || utf8.RuneCountInString(p.Address) > 250 ||
		(p.Kind != "posko" && p.Kind != "assembly_point") ||
		pack == nil || p.Lat == nil || p.Lng == nil {
		return Shelter{}, ErrInvalid
	}
	if !geo.InIndonesia(*p.Lat, *p.Lng) {
		return Shelter{}, ErrOutsideRegion
	}

	existing, err := readShelter(s.db.QueryRowContext(ctx, `SELECT `+shelterFields+
		` FROM poskos WHERE device_id = ? AND request_id = ?`, deviceID, p.RequestID))
	if err == nil {
		return existing, nil
	}
	if !errors.Is(err, ErrNotFound) {
		return Shelter{}, err
	}

	if !confirmHazard {
		if hits := hazard.Check(s.zonesFor(ctx, pack), hazard.PoskoKinds, *p.Lat, *p.Lng); len(hits) > 0 {
			return Shelter{}, &ZoneError{Hits: hits}
		}
	}

	var active int
	if err := s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM poskos WHERE device_id = ? AND state = 'published'`,
		deviceID).Scan(&active); err != nil {
		return Shelter{}, err
	}
	if active >= MaxActivePerDevice {
		return Shelter{}, ErrLimit
	}

	now := s.Now().Unix()
	id := "community-" + strings.ToLower(rand.Text())
	if _, err := s.db.ExecContext(ctx, `INSERT INTO poskos
		(id, device_id, request_id, region_slug, name, kind, address, latitude, longitude, capacity, description, needs, state, created_at, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'published', ?, ?)
		ON CONFLICT (device_id, request_id) DO NOTHING`,
		id, deviceID, p.RequestID, p.RegionSlug, p.Name, p.Kind, p.Address, *p.Lat, *p.Lng,
		p.Capacity, p.Description, p.Needs, now, now); err != nil {
		return Shelter{}, err
	}
	return readShelter(s.db.QueryRowContext(ctx, `SELECT `+shelterFields+
		` FROM poskos WHERE device_id = ? AND request_id = ?`, deviceID, p.RequestID))
}

func (s *Store) Mine(ctx context.Context, deviceID string) ([]Shelter, error) {
	return readShelters(s.db.QueryContext(ctx, `SELECT `+shelterFields+
		` FROM poskos WHERE device_id = ? ORDER BY updated_at DESC, id`, deviceID))
}

func (s *Store) Update(ctx context.Context, deviceID, id string, d Details) (Shelter, error) {
	if !d.normalize() {
		return Shelter{}, ErrInvalid
	}
	return readShelter(s.db.QueryRowContext(ctx, `UPDATE poskos
		SET description = ?, needs = ?, capacity = ?, updated_at = ?
		WHERE id = ? AND device_id = ? AND state = 'published'
		RETURNING `+shelterFields,
		d.Description, d.Needs, d.Capacity, s.Now().Unix(), id, deviceID))
}

func (s *Store) Archive(ctx context.Context, deviceID, id string) (Shelter, error) {
	return readShelter(s.db.QueryRowContext(ctx, `UPDATE poskos
		SET state = 'archived', updated_at = CASE WHEN state = 'archived' THEN updated_at ELSE ? END
		WHERE id = ? AND device_id = ?
		RETURNING `+shelterFields, s.Now().Unix(), id, deviceID))
}

func (s *Store) published(ctx context.Context, slug string) ([]Shelter, error) {
	return readShelters(s.db.QueryContext(ctx, `SELECT `+shelterFields+
		` FROM poskos WHERE region_slug = ? AND state = 'published' ORDER BY id`, slug))
}
