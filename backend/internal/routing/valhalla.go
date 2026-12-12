package routing

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/hazard"
)

var (
	ErrNoRoute     = errors.New("no_route")
	ErrUnavailable = errors.New("routing_unavailable")
)

type Point struct {
	Lat float64
	Lng float64
}

type Ring = hazard.Ring

type Cell struct {
	OK        bool
	DurationS float64
	DistanceM float64
}

type Leg struct {
	DistanceM   int
	DurationS   int
	Coordinates [][2]float64
	Steps       []Step
}

type Client struct {
	base string
	http *http.Client
}

func NewClient(base string) *Client {
	return &Client{base: strings.TrimRight(base, "/"), http: &http.Client{Timeout: 12 * time.Second}}
}

type vPoint struct {
	Lat float64 `json:"lat"`
	Lon float64 `json:"lon"`
}

func vp(p Point) vPoint { return vPoint{Lat: p.Lat, Lon: p.Lng} }

func (c *Client) post(ctx context.Context, path string, body, out any) error {
	raw, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.base+path, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(req)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return fmt.Errorf("%w: %v", ErrUnavailable, err)
	}
	if resp.StatusCode != http.StatusOK {
		var e struct {
			Code int    `json:"error_code"`
			Text string `json:"error"`
		}
		json.Unmarshal(data, &e)
		if e.Code == 442 || e.Code == 171 || e.Code == 170 {
			return ErrNoRoute
		}
		return fmt.Errorf("%w: valhalla %d %s", ErrUnavailable, resp.StatusCode, e.Text)
	}
	return json.Unmarshal(data, out)
}

func rings(exclude []Ring) any {
	if len(exclude) == 0 {
		return nil
	}
	return exclude
}

func (c *Client) Matrix(ctx context.Context, costing string, from Point, to []Point, exclude []Ring) ([]Cell, error) {
	targets := make([]vPoint, len(to))
	for i, p := range to {
		targets[i] = vp(p)
	}
	req := map[string]any{"sources": []vPoint{vp(from)}, "targets": targets, "costing": costing}
	if r := rings(exclude); r != nil {
		req["exclude_polygons"] = r
	}
	var res struct {
		Rows [][]struct {
			Time     *float64 `json:"time"`
			Distance *float64 `json:"distance"`
		} `json:"sources_to_targets"`
	}
	if err := c.post(ctx, "/sources_to_targets", req, &res); err != nil {
		return nil, err
	}
	cells := make([]Cell, len(to))
	if len(res.Rows) == 0 {
		return cells, nil
	}
	for i, cell := range res.Rows[0] {
		if i >= len(cells) || cell.Time == nil || cell.Distance == nil {
			continue
		}
		cells[i] = Cell{OK: true, DurationS: *cell.Time, DistanceM: *cell.Distance * 1000}
	}
	return cells, nil
}

func (c *Client) Route(ctx context.Context, costing string, from, to Point, exclude []Ring) (*Leg, error) {
	req := map[string]any{
		"locations":       []vPoint{vp(from), vp(to)},
		"costing":         costing,
		"directions_type": "maneuvers",
	}
	if r := rings(exclude); r != nil {
		req["exclude_polygons"] = r
	}
	var res struct {
		Trip struct {
			Summary struct {
				Length float64 `json:"length"`
				Time   float64 `json:"time"`
			} `json:"summary"`
			Legs []struct {
				Shape     string     `json:"shape"`
				Maneuvers []maneuver `json:"maneuvers"`
			} `json:"legs"`
		} `json:"trip"`
	}
	if err := c.post(ctx, "/route", req, &res); err != nil {
		return nil, err
	}
	if len(res.Trip.Legs) == 0 {
		return nil, ErrNoRoute
	}
	return &Leg{
		DistanceM:   int(res.Trip.Summary.Length*1000 + 0.5),
		DurationS:   int(res.Trip.Summary.Time + 0.5),
		Coordinates: decodePolyline6(res.Trip.Legs[0].Shape),
		Steps:       steps(res.Trip.Legs[0].Maneuvers),
	}, nil
}

func (c *Client) Heights(ctx context.Context, points []Point) ([]*float64, error) {
	shape := make([]vPoint, len(points))
	for i, p := range points {
		shape[i] = vp(p)
	}
	var res struct {
		Height []*float64 `json:"height"`
	}
	if err := c.post(ctx, "/height", map[string]any{"shape": shape, "range": false}, &res); err != nil {
		return nil, err
	}
	out := make([]*float64, len(points))
	copy(out, res.Height)
	return out, nil
}

func decodePolyline6(s string) [][2]float64 {
	var out [][2]float64
	var lat, lng int
	for i := 0; i < len(s); {
		var vals [2]int
		for k := range vals {
			shift, result := 0, 0
			for i < len(s) {
				b := int(s[i]) - 63
				i++
				result |= (b & 0x1f) << shift
				shift += 5
				if b < 0x20 {
					break
				}
			}
			if result&1 != 0 {
				result = ^(result >> 1)
			} else {
				result >>= 1
			}
			vals[k] = result
		}
		lat += vals[0]
		lng += vals[1]
		out = append(out, [2]float64{float64(lng) / 1e6, float64(lat) / 1e6})
	}
	return out
}
