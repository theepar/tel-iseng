package magma

import "time"

type VolcanoLevel struct {
	Code           string   `json:"code"`
	Name           string   `json:"name"`
	Level          int      `json:"level"`
	Status         string   `json:"status"`
	Since          string   `json:"since,omitempty"`
	Lat            *float64 `json:"lat"`
	Lng            *float64 `json:"lng"`
	DangerRadiusKm *float64 `json:"danger_radius_km"`
	Rekomendasi    string   `json:"rekomendasi,omitempty"`
	Region         string   `json:"region,omitempty"`
}

type Eruption struct {
	ID          string   `json:"id"`
	Code        string   `json:"code"`
	Datetime    string   `json:"datetime"`
	Lat         *float64 `json:"lat"`
	Lng         *float64 `json:"lng"`
	Rekomendasi string   `json:"rekomendasi,omitempty"`
}

type Earthquake struct {
	ID                string   `json:"id"`
	Datetime          string   `json:"datetime"`
	Magnitude         *float64 `json:"magnitude"`
	Kedalaman         string   `json:"kedalaman,omitempty"`
	Lat               *float64 `json:"lat"`
	Lng               *float64 `json:"lng"`
	BerpotensiTsunami bool     `json:"berpotensi_tsunami"`
	Rekomendasi       string   `json:"rekomendasi,omitempty"`
}

type GroundMovement struct {
	ID            string   `json:"id"`
	Datetime      string   `json:"datetime"`
	Lat           *float64 `json:"lat"`
	Lng           *float64 `json:"lng"`
	KabupatenKota string   `json:"kabupaten_kota,omitempty"`
	Rekomendasi   string   `json:"rekomendasi,omitempty"`
}

type Status struct {
	FetchedAt            time.Time       `json:"fetched_at"`
	ExpiresAt            time.Time       `json:"expires_at"`
	Source               string          `json:"source"`
	Stale                bool            `json:"stale"`
	Partial              bool            `json:"partial"`
	VolcanoLevels        []VolcanoLevel  `json:"volcano_levels"`
	LatestEruption       *Eruption       `json:"latest_eruption"`
	LatestEarthquake     *Earthquake     `json:"latest_earthquake"`
	LatestGroundMovement *GroundMovement `json:"latest_ground_movement"`
}

type VarReport struct {
	Code           string    `json:"code"`
	Name           string    `json:"name,omitempty"`
	Level          int       `json:"level,omitempty"`
	Status         string    `json:"status,omitempty"`
	Rekomendasi    string    `json:"rekomendasi"`
	DangerRadiusKm *float64  `json:"danger_radius_km"`
	FetchedAt      time.Time `json:"fetched_at"`
	Source         string    `json:"source"`
}
