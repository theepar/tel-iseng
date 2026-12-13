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
	zoneKinds    = []string{"krb3", "krb2", "krb1", "lahar", "landslide", "tsunami", "other"}
	contactTypes = []string{"bpbd", "sar", "police", "health", "posko"}
)

type Store struct {
	tilesDir string
	regions  map[string]*Pack
	order    []string
}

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
		if e.Name() == BasemapSlug {
			return nil, fmt.Errorf("region %s: slug is reserved for the basemap", e.Name())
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
			pack.Region.TilesSizeBytes = fi.Size()
		}
		s.regions[pack.Region.Slug] = pack
		s.order = append(s.order, pack.Region.Slug)
	}
	slices.Sort(s.order)
	return s, nil
}

func (s *Store) TilesPath(slug string) string {
	return filepath.Join(s.tilesDir, slug+".mbtiles")
}

func (s *Store) Get(slug string) *Pack {
	return s.regions[slug]
}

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

func (s *Store) Regions() []*Region {
	out := make([]*Region, 0, len(s.order))
	for _, slug := range s.order {
		out = append(out, s.regions[slug].Region)
	}
	return out
}

func (s *Store) HasTiles(slug string) bool {
	if slug == BasemapSlug {
		return s.Basemap() != nil
	}
	for _, pack := range vectorPacks {
		if slug == pack.slug {
			info, err := os.Stat(s.TilesPath(slug))
			return err == nil && info.Mode().IsRegular() && info.Size() > 0
		}
	}
	p := s.regions[slug]
	return p != nil && p.Region.TilesURL != ""
}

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

const hazardFile = "hazard_zones.geojson"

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
	if b, err := os.ReadFile(filepath.Join(dir, hazardFile)); err == nil {
		raw[hazardFile] = b
		fmt.Fprintf(h, "%s\x00%d\x00", hazardFile, len(b))
		h.Write(b)
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}

	var reg Region
	if err := decodeStrict(raw["region.json"], &reg); err != nil {
		return nil, fmt.Errorf("region.json: %w", err)
	}
	reg.DataVersion = hex.EncodeToString(h.Sum(nil))[:12]
	reg.TilesURL, reg.TilesSizeMB, reg.TilesSizeBytes = "", 0, 0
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

	var zones []HazardZone
	if b, ok := raw[hazardFile]; ok {
		if zones, err = parseHazardZones(b, &reg); err != nil {
			return nil, fmt.Errorf("%s: %w", hazardFile, err)
		}
	}

	return &Pack{
		Changed:     true,
		DataVersion: reg.DataVersion,
		Region:      &reg,
		Shelters:    shelters,
		Routes:      routes,
		Contacts:    contacts,
		HazardZones: zones,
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

type polygonCollection struct {
	Type     string `json:"type"`
	Features []struct {
		Type       string          `json:"type"`
		Properties json.RawMessage `json:"properties"`
		Geometry   struct {
			Type        string         `json:"type"`
			Coordinates [][][2]float64 `json:"coordinates"`
		} `json:"geometry"`
	} `json:"features"`
}

type zoneProps struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	Kind       string `json:"kind"`
	HazardType string `json:"hazard_type"`
	Notes      string `json:"notes"`
}

const maxZonePoints = 2000

func parseHazardZones(b []byte, r *Region) ([]HazardZone, error) {
	var fc polygonCollection
	if err := json.Unmarshal(b, &fc); err != nil {
		return nil, err
	}
	if fc.Type != "FeatureCollection" {
		return nil, errors.New("must be a FeatureCollection")
	}

	ids := map[string]bool{}
	points := 0
	zones := make([]HazardZone, 0, len(fc.Features))
	for i, f := range fc.Features {
		var p zoneProps
		if err := decodeStrict(f.Properties, &p); err != nil {
			return nil, fmt.Errorf("feature %d properties: %w", i, err)
		}
		g := f.Geometry
		switch {
		case p.ID == "" || ids[p.ID]:
			return nil, fmt.Errorf("feature %d: missing or duplicate id %q", i, p.ID)
		case strings.TrimSpace(p.Name) == "":
			return nil, fmt.Errorf("feature %d: name is required", i)
		case !slices.Contains(zoneKinds, p.Kind):
			return nil, fmt.Errorf("feature %d: bad kind %q", i, p.Kind)
		case !slices.Contains(hazardTypes, p.HazardType):
			return nil, fmt.Errorf("feature %d: bad hazard_type %q", i, p.HazardType)
		case g.Type != "Polygon" || len(g.Coordinates) == 0:
			return nil, fmt.Errorf("feature %d: geometry must be a Polygon", i)
		}
		for _, ring := range g.Coordinates {
			if len(ring) < 4 || ring[0] != ring[len(ring)-1] {
				return nil, fmt.Errorf("feature %d: each ring needs 4+ points and must be closed", i)
			}
			for _, c := range ring {
				if !geo.InBBox(r.BBox, c[1], c[0]) {
					return nil, fmt.Errorf("feature %d: point outside region bbox", i)
				}
			}
			points += len(ring)
		}
		if points > maxZonePoints {
			return nil, fmt.Errorf("more than %d points in total; simplify the shapes", maxZonePoints)
		}
		ids[p.ID] = true

		geom, _ := json.Marshal(g)
		zones = append(zones, HazardZone{
			ID: p.ID, Name: p.Name, Kind: p.Kind, HazardType: p.HazardType, Notes: p.Notes, Geometry: geom,
		})
	}
	return zones, nil
}

func decodeStrict(b []byte, v any) error {
	dec := json.NewDecoder(strings.NewReader(string(b)))
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}
