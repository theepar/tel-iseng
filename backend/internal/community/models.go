package community

type Details struct {
	Description string `json:"description"`
	Needs       string `json:"needs"`
	Capacity    int    `json:"capacity"`
}

type Proposal struct {
	RequestID  string   `json:"request_id"`
	RegionSlug string   `json:"region_slug"`
	Name       string   `json:"name"`
	Kind       string   `json:"type"`
	Address    string   `json:"address"`
	Lat        *float64 `json:"lat"`
	Lng        *float64 `json:"lng"`
	Details
}

type Shelter struct {
	ID         string  `json:"id"`
	RegionSlug string  `json:"region_slug"`
	Name       string  `json:"name"`
	Kind       string  `json:"type"`
	Address    string  `json:"address"`
	Lat        float64 `json:"lat"`
	Lng        float64 `json:"lng"`
	Details
	State       string `json:"state"`
	UpdatedAt   int64  `json:"updated_at"`
	InheritedAt int64  `json:"inherited_at,omitempty"`
}
