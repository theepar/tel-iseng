// Package region loads region data packs (shelters, evacuation routes,
// emergency contacts) from files in git. There is no admin UI: data changes
// go through a commit and a redeploy, which keeps an audit trail.
//
// Layout per region: <dataDir>/regions/<slug>/
//
//	region.json      region metadata
//	shelters.json    array of shelters
//	routes.geojson   FeatureCollection of LineString routes
//	contacts.json    array of emergency contacts
//
// Raster tiles live at <dataDir>/tiles/<slug>.mbtiles (not in git).
package region

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"

	"github.com/theepar/tel-iseng/backend/internal/geo"
)

var (
	slugRe = regexp.MustCompile(`^[a-z0-9]+(?:-[a-z0-9]+)*$`)
	codeRe = regexp.MustCompile(`^[A-Z]{3}$`)

	shelterTypes = []string{"assembly_point", "shelter", "posko", "health"}
	facilities   = []string{"water", "toilet", "medical", "power", "kitchen", "accessible"}
	hazardTypes  = []string{"volcano", "earthquake", "tsunami", "ground_movement"}
	contactTypes = []string{"bpbd", "sar", "police", "health", "posko"}
)

type Region struct {
	Slug         string     `json:"slug"`
	Name         string     `json:"name"`
	BBox         [4]float64 `json:"bbox"`   // [minLng, minLat, maxLng, maxLat]
	Center       [2]float64 `json:"center"` // [lng, lat]
	VolcanoCodes []string   `json:"volcano_codes"`
	MinZoom      int        `json:"min_zoom"`
	MaxZoom      int        `json:"max_zoom"`
	Published    bool       `json:"published"`

	DataVersion string  `json:"data_version"`
	TilesURL    string  `json:"tiles_url,omitempty"`
	TilesSizeMB float64 `json:"tiles_size_mb"`
}

type Shelter struct {
	ID           string   `json:"id"`
	Name         string   `json:"name"`
	Type         string   `json:"type"`
	Lat          float64  `json:"lat"`
	Lng          float64  `json:"lng"`
	Capacity     int      `json:"capacity"`
	Facilities   []string `json:"facilities"`
	Address      string   `json:"address"`
	ContactPhone string   `json:"contact_phone"`
	Active       bool     `json:"active"`
}

type Route struct {
	ID          string          `json:"id"`
	Name        string          `json:"name"`
	ToShelter   string          `json:"to_shelter"`
	HazardTypes []string        `json:"hazard_types"`
	Notes       string          `json:"notes"`
	Active      bool            `json:"active"`
	Geometry    json.RawMessage `json:"geometry"`
	DistanceM   int             `json:"distance_m"`
	EstWalkMin  int             `json:"est_walk_min"`
}

type Contact struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Type   string `json:"type"`
	Phone  string `json:"phone"`
	SMSSOS bool   `json:"sms_sos"`
}

// Pack is everything a phone needs to work offline in one region.
type Pack struct {
	Changed     bool      `json:"changed"`
	DataVersion string    `json:"data_version"`
	Region      *Region   `json:"region,omitempty"`
	Shelters    []Shelter `json:"shelters,omitempty"`
	Routes      []Route   `json:"routes,omitempty"`
	Contacts    []Contact `json:"contacts,omitempty"`
}

// Store holds all published regions in memory. It is read-only after Load.
type Store struct {
	tilesDir string
	regions  map[string]*Pack
	order    []string
}

// Load reads and validates every region under dataDir/regions. Any invalid
// file fails the whole load, so bad data never reaches phones.
func Load(dataDir string) (*Store, error) {
	s := &Store{tilesDir: filepath.Join(dataDir, "tiles"), regions: map[string]*Pack{}}

	entries, err := os.ReadDir(filepath.Join(dataDir, "regions"))
	if err != nil {
		return nil, fmt.Errorf("read regions dir: %w", err)
	}
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		pack, err := loadRegion(filepath.Join(dataDir, "regions", e.Name()))
		if err != nil {
			return nil, fmt.Errorf("region %s: %w", e.Name(), err)
		}
		if pack.Region.Slug != e.Name() {
			return nil, fmt.Errorf("region %s: slug %q must match folder name", e.Name(), pack.Region.Slug)
		}
		if !pack.Region.Published {
			continue
		}
		if fi, err := os.Stat(s.TilesPath(pack.Region.Slug)); err == nil && !fi.IsDir() {
			pack.Region.TilesURL = "/tiles/" + pack.Region.Slug + ".mbtiles"
			pack.Region.TilesSizeMB = math.Round(float64(fi.Size())/(1<<20)*10) / 10
		}
		s.regions[pack.Region.Slug] = pack
		s.order = append(s.order, pack.Region.Slug)
	}
	slices.Sort(s.order)
	return s, nil
}

// TilesPath returns the MBTiles file location for a slug.
func (s *Store) TilesPath(slug string) string {
	return filepath.Join(s.tilesDir, slug+".mbtiles")
}

// Get returns the full pack, or nil if the region is unknown or unpublished.
func (s *Store) Get(slug string) *Pack {
	return s.regions[slug]
}

// Since returns the pack, or a small "unchanged" answer when the phone already
// holds the current version.
func (s *Store) Since(slug, version string) *Pack {
	p := s.regions[slug]
	if p == nil {
		return nil
	}
	if version != "" && version == p.DataVersion {
		return &Pack{Changed: false, DataVersion: p.DataVersion}
	}
	return p
}

// Regions lists region metadata in slug order.
func (s *Store) Regions() []*Region {
	out := make([]*Region, 0, len(s.order))
	for _, slug := range s.order {
		out = append(out, s.regions[slug].Region)
	}
	return out
}

// HasTiles reports whether a tiles file exists for a published region.
func (s *Store) HasTiles(slug string) bool {
	p := s.regions[slug]
	return p != nil && p.Region.TilesURL != ""
}

// VolcanoCodes returns the union of volcano codes of all regions.
func (s *Store) VolcanoCodes() []string {
	var codes []string
	for _, p := range s.regions {
		for _, c := range p.Region.VolcanoCodes {
			if !slices.Contains(codes, c) {
				codes = append(codes, c)
			}
		}
	}
	slices.Sort(codes)
	return codes
}

var packFiles = []string{"region.json", "shelters.json", "routes.geojson", "contacts.json"}

func loadRegion(dir string) (*Pack, error) {
	raw := map[string][]byte{}
	h := sha256.New()
	for _, name := range packFiles {
		b, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return nil, err
		}
		raw[name] = b
		fmt.Fprintf(h, "%s\x00%d\x00", name, len(b))
		h.Write(b)
	}

	var reg Region
	if err := decodeStrict(raw["region.json"], &reg); err != nil {
		return nil, fmt.Errorf("region.json: %w", err)
	}
	reg.DataVersion = hex.EncodeToString(h.Sum(nil))[:12]
	reg.TilesURL, reg.TilesSizeMB = "", 0
	if err := validateRegion(&reg); err != nil {
		return nil, fmt.Errorf("region.json: %w", err)
	}

	var shelters []Shelter
	if err := decodeStrict(raw["shelters.json"], &shelters); err != nil {
		return nil, fmt.Errorf("shelters.json: %w", err)
	}
	shelterIDs := map[string]bool{}
	for i := range shelters {
		if err := validateShelter(&shelters[i], &reg, shelterIDs); err != nil {
			return nil, fmt.Errorf("shelters.json[%d]: %w", i, err)
		}
	}

	routes, err := parseRoutes(raw["routes.geojson"], &reg, shelterIDs)
	if err != nil {
		return nil, fmt.Errorf("routes.geojson: %w", err)
	}

	var contacts []Contact
	if err := decodeStrict(raw["contacts.json"], &contacts); err != nil {
		return nil, fmt.Errorf("contacts.json: %w", err)
	}
	contactIDs := map[string]bool{}
	for i, c := range contacts {
		if err := validateContact(c, contactIDs); err != nil {
			return nil, fmt.Errorf("contacts.json[%d]: %w", i, err)
		}
	}

	return &Pack{
		Changed:     true,
		DataVersion: reg.DataVersion,
		Region:      &reg,
		Shelters:    shelters,
		Routes:      routes,
		Contacts:    contacts,
	}, nil
}

func validateRegion(r *Region) error {
	switch {
	case !slugRe.MatchString(r.Slug):
		return fmt.Errorf("bad slug %q", r.Slug)
	case strings.TrimSpace(r.Name) == "":
		return errors.New("name is required")
	case r.BBox[0] >= r.BBox[2] || r.BBox[1] >= r.BBox[3]:
		return errors.New("bbox must be [minLng, minLat, maxLng, maxLat]")
	case !geo.InBBox(r.BBox, r.Center[1], r.Center[0]):
		return errors.New("center must be inside bbox")
	case r.MinZoom < 0 || r.MaxZoom > 20 || r.MinZoom > r.MaxZoom:
		return errors.New("bad zoom range")
	}
	for _, c := range r.VolcanoCodes {
		if !codeRe.MatchString(c) {
			return fmt.Errorf("bad volcano code %q", c)
		}
	}
	return nil
}

func validateShelter(s *Shelter, r *Region, ids map[string]bool) error {
	switch {
	case s.ID == "" || ids[s.ID]:
		return fmt.Errorf("missing or duplicate id %q", s.ID)
	case strings.TrimSpace(s.Name) == "":
		return errors.New("name is required")
	case !slices.Contains(shelterTypes, s.Type):
		return fmt.Errorf("bad type %q", s.Type)
	case !geo.InBBox(r.BBox, s.Lat, s.Lng):
		return errors.New("location outside region bbox")
	case s.Capacity < 0:
		return errors.New("capacity must be >= 0")
	}
	for _, f := range s.Facilities {
		if !slices.Contains(facilities, f) {
			return fmt.Errorf("bad facility %q", f)
		}
	}
	ids[s.ID] = true
	return nil
}

func validateContact(c Contact, ids map[string]bool) error {
	switch {
	case c.ID == "" || ids[c.ID]:
		return fmt.Errorf("missing or duplicate id %q", c.ID)
	case strings.TrimSpace(c.Name) == "":
		return errors.New("name is required")
	case !slices.Contains(contactTypes, c.Type):
		return fmt.Errorf("bad type %q", c.Type)
	case strings.TrimSpace(c.Phone) == "":
		return errors.New("phone is required")
	}
	ids[c.ID] = true
	return nil
}

type featureCollection struct {
	Type     string `json:"type"`
	Features []struct {
		Type       string          `json:"type"`
		Properties json.RawMessage `json:"properties"`
		Geometry   struct {
			Type        string       `json:"type"`
			Coordinates [][2]float64 `json:"coordinates"`
		} `json:"geometry"`
	} `json:"features"`
}

type routeProps struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	ToShelter   string   `json:"to_shelter"`
	HazardTypes []string `json:"hazard_types"`
	Notes       string   `json:"notes"`
	Active      bool     `json:"active"`
}

func parseRoutes(b []byte, r *Region, shelterIDs map[string]bool) ([]Route, error) {
	var fc featureCollection
	if err := json.Unmarshal(b, &fc); err != nil {
		return nil, err
	}
	if fc.Type != "FeatureCollection" {
		return nil, errors.New("must be a FeatureCollection")
	}

	ids := map[string]bool{}
	routes := make([]Route, 0, len(fc.Features))
	for i, f := range fc.Features {
		var p routeProps
		if err := decodeStrict(f.Properties, &p); err != nil {
			return nil, fmt.Errorf("feature %d properties: %w", i, err)
		}
		g := f.Geometry
		switch {
		case p.ID == "" || ids[p.ID]:
			return nil, fmt.Errorf("feature %d: missing or duplicate id %q", i, p.ID)
		case strings.TrimSpace(p.Name) == "":
			return nil, fmt.Errorf("feature %d: name is required", i)
		case !shelterIDs[p.ToShelter]:
			return nil, fmt.Errorf("feature %d: to_shelter %q not found", i, p.ToShelter)
		case g.Type != "LineString" || len(g.Coordinates) < 2:
			return nil, fmt.Errorf("feature %d: geometry must be a LineString with 2+ points", i)
		}
		for _, h := range p.HazardTypes {
			if !slices.Contains(hazardTypes, h) {
				return nil, fmt.Errorf("feature %d: bad hazard type %q", i, h)
			}
		}
		for _, c := range g.Coordinates {
			if !geo.InBBox(r.BBox, c[1], c[0]) {
				return nil, fmt.Errorf("feature %d: point outside region bbox", i)
			}
		}
		ids[p.ID] = true

		geom, _ := json.Marshal(g)
		dist := geo.LineLength(g.Coordinates)
		routes = append(routes, Route{
			ID:          p.ID,
			Name:        p.Name,
			ToShelter:   p.ToShelter,
			HazardTypes: p.HazardTypes,
			Notes:       p.Notes,
			Active:      p.Active,
			Geometry:    geom,
			DistanceM:   int(math.Round(dist)),
			EstWalkMin:  geo.WalkMinutes(dist),
		})
	}
	return routes, nil
}

func decodeStrict(b []byte, v any) error {
	dec := json.NewDecoder(strings.NewReader(string(b)))
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}
