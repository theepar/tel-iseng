package region

import "encoding/json"

type Region struct {
	Slug         string     `json:"slug"`
	Name         string     `json:"name"`
	BBox         [4]float64 `json:"bbox"`
	Center       [2]float64 `json:"center"`
	VolcanoCodes []string   `json:"volcano_codes"`
	MinZoom      int        `json:"min_zoom"`
	MaxZoom      int        `json:"max_zoom"`
	Published    bool       `json:"published"`

	DataVersion string  `json:"data_version"`
	TilesURL    string  `json:"tiles_url,omitempty"`
	TilesSizeMB float64 `json:"tiles_size_mb"`
	// TilesSizeBytes is exact so the app can check free storage before downloading.
	TilesSizeBytes int64 `json:"tiles_size_bytes"`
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
	Source       string   `json:"source,omitempty"`
	Description  string   `json:"description,omitempty"`
	Needs        string   `json:"needs,omitempty"`
	UpdatedAt    int64    `json:"updated_at,omitempty"`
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

type Pack struct {
	Changed     bool         `json:"changed"`
	DataVersion string       `json:"data_version"`
	Region      *Region      `json:"region,omitempty"`
	Shelters    []Shelter    `json:"shelters,omitempty"`
	Routes      []Route      `json:"routes,omitempty"`
	Contacts    []Contact    `json:"contacts,omitempty"`
	HazardZones []HazardZone `json:"hazard_zones,omitempty"`
}

// HazardZone is a fixed danger area (for example a volcano hazard map zone).
// Routing must avoid it. Live danger radii come from MAGMA status instead.
type HazardZone struct {
	ID         string          `json:"id"`
	Name       string          `json:"name"`
	Kind       string          `json:"kind"`
	HazardType string          `json:"hazard_type"`
	Notes      string          `json:"notes,omitempty"`
	Geometry   json.RawMessage `json:"geometry"`
}
