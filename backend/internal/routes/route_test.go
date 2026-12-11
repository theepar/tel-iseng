package routes

import (
	"encoding/json"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/routing"
)

func polyNum(v int) string {
	v <<= 1
	if v < 0 {
		v = ^v
	}
	var out []byte
	for v >= 0x20 {
		out = append(out, byte((0x20|(v&0x1f))+63))
		v >>= 5
	}
	return string(append(out, byte(v+63)))
}

func polyline6(pts [][2]float64) string {
	var b strings.Builder
	var plat, plng int
	for _, p := range pts {
		lat, lng := int(math.Round(p[1]*1e6)), int(math.Round(p[0]*1e6))
		b.WriteString(polyNum(lat - plat))
		b.WriteString(polyNum(lng - plng))
		plat, plng = lat, lng
	}
	return b.String()
}

func fakeValhallaServer(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("POST /sources_to_targets", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Targets []any `json:"targets"`
		}
		json.NewDecoder(r.Body).Decode(&body)
		row := []map[string]any{}
		for i := range body.Targets {
			row = append(row, map[string]any{"time": 300 + 60*i, "distance": 2.0 + float64(i)})
		}
		json.NewEncoder(w).Encode(map[string]any{"sources_to_targets": [][]map[string]any{row}})
	})
	mux.HandleFunc("POST /route", func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"trip": map[string]any{
			"summary": map[string]any{"length": 2.5, "time": 420},
			"legs":    []map[string]any{{"shape": polyline6([][2]float64{{110.42, -7.62}, {110.43, -7.60}})}},
		}})
	})
	mux.HandleFunc("POST /height", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Shape []any `json:"shape"`
		}
		json.NewDecoder(r.Body).Decode(&body)
		h := make([]any, len(body.Shape))
		for i := range h {
			h[i] = 400 + 20*i
		}
		json.NewEncoder(w).Encode(map[string]any{"height": h})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv
}

func routeServer(t *testing.T) *testServer {
	t.Helper()
	fake := fakeValhallaServer(t)
	return newTestServer(t, false, func(d *Deps) {
		d.Route = routing.NewAdvisor(community.NewStore(d.DB, d.Regions), closures.NewStore(d.DB, d.Regions), routing.NewClient(fake.URL))
	})
}

const routeBase = "/api/regions/magelang-sleman/route-advice"

func TestRouteAdviceOverHTTP(t *testing.T) {
	ts := routeServer(t)
	var a routing.Advice
	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&mode=pedestrian&limit=2", nil, nil, &a); code != http.StatusOK {
		t.Fatalf("advice: HTTP %d", code)
	}
	if a.Region != "magelang-sleman" || a.Mode != "pedestrian" || len(a.Options) != 2 || a.Disclaimer == "" ||
		a.Origin.ElevationM == nil || a.Options[0].Rank != 1 || len(a.Options[0].Geometry.Coordinates) != 2 {
		t.Fatalf("advice: %+v", a)
	}
	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42", nil, nil, &a); code != http.StatusOK || a.Mode != "auto" || len(a.Options) != 3 {
		t.Fatalf("defaults to auto mode and 3 options: HTTP %d %+v", code, a)
	}
}

func TestRouteAdviceRejectsBadInput(t *testing.T) {
	ts := routeServer(t)
	cases := []struct {
		query string
		code  int
		err   string
	}{
		{"", 400, "bad_location"},
		{"?lat=x&lng=110.42", 400, "bad_location"},
		{"?lat=91&lng=110.42", 400, "bad_location"},
		{"?lat=-7.62&lng=110.42&mode=boat", 400, "bad_mode"},
		{"?lat=-7.62&lng=110.42&limit=0", 400, "bad_limit"},
		{"?lat=-7.62&lng=110.42&limit=6", 400, "bad_limit"},
		{"?lat=10&lng=10", 400, "out_of_region"},
	}
	for _, c := range cases {
		if code, e := ts.errorCode("GET", routeBase+c.query, nil, nil); code != c.code || e != c.err {
			t.Errorf("%q: HTTP %d %q, want %d %q", c.query, code, e, c.code, c.err)
		}
	}
	if code, e := ts.errorCode("GET", "/api/regions/nowhere/route-advice?lat=-7.62&lng=110.42", nil, nil); code != 404 || e != "region_not_found" {
		t.Errorf("unknown region: HTTP %d %q", code, e)
	}
}

func TestRouteAdviceUnavailableWithoutValhalla(t *testing.T) {
	ts := newTestServer(t, false)
	if code, e := ts.errorCode("GET", routeBase+"?lat=-7.62&lng=110.42", nil, nil); code != http.StatusServiceUnavailable || e != "routing_unavailable" {
		t.Fatalf("no upstream configured: HTTP %d %q", code, e)
	}
}

func TestRouteAdviceIsRateLimitedPerIP(t *testing.T) {
	ts := routeServer(t)
	var last int
	for range 21 {
		last = ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&limit=1", nil, nil, nil)
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("the 21st request within a minute: HTTP %d", last)
	}
}
