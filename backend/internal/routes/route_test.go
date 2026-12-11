package routes

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"math"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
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
		{"?lat=-7.62&lng=110.42&people=0", 400, "bad_people"},
		{"?lat=-7.62&lng=110.42&people=501", 400, "bad_people"},
		{"?lat=-7.62&lng=110.42&people=many", 400, "bad_people"},
		{"?lat=-7.62&lng=110.42&needs=", 400, "bad_needs"},
		{"?lat=-7.62&lng=110.42&needs=wifi", 400, "bad_needs"},
		{"?lat=-7.62&lng=110.42&needs=water,", 400, "bad_needs"},
		{"?lat=-7.62&lng=110.42&heading=-1", 400, "bad_heading"},
		{"?lat=-7.62&lng=110.42&heading=361", 400, "bad_heading"},
		{"?lat=-7.62&lng=110.42&heading=NaN", 400, "bad_heading"},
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
	for range RouteAdvicePerIPPerMinute + 1 {
		last = ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&limit=1", nil, nil, nil)
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("request over the per-IP limit: HTTP %d", last)
	}
}

func optionIDs(a routing.Advice) []string {
	var ids []string
	for _, o := range a.Options {
		ids = append(ids, o.Destination.ID)
	}
	return ids
}

func TestRouteAdviceNeedsPeopleAndHeadingOverHTTP(t *testing.T) {
	ts := routeServer(t)
	var plain, withNeeds, withPeople, behind routing.Advice
	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42", nil, nil, &plain); code != http.StatusOK {
		t.Fatalf("plain: HTTP %d", code)
	}
	if ids := optionIDs(plain); len(ids) != 3 || ids[0] != "shl-posko-1" {
		t.Fatalf("the posko comes first without needs: %v", ids)
	}
	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&needs=Accessible,accessible", nil, nil, &withNeeds); code != http.StatusOK {
		t.Fatalf("needs: HTTP %d", code)
	}
	if ids := optionIDs(withNeeds); len(ids) != 3 || ids[0] != "shl-posko-1" {
		t.Fatalf("a posko stays first even without wheelchair access: %v", ids)
	}
	var barak routing.Option
	for _, o := range withNeeds.Options {
		if o.Destination.ID == "shl-barak-1" {
			barak = o
		}
	}
	if !slices.Contains(barak.Reasons, "Fasilitas sesuai kebutuhan: accessible.") || len(barak.Warnings) != 0 {
		t.Fatalf("barak: %+v", barak)
	}
	var posko routing.Option
	for _, o := range withNeeds.Options {
		if o.Destination.ID == "shl-posko-1" {
			posko = o
		}
	}
	if !slices.Contains(posko.Warnings, "Tidak tersedia: accessible.") {
		t.Fatalf("posko: %+v", posko)
	}

	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&people=100", nil, nil, &withPeople); code != http.StatusOK {
		t.Fatalf("people: HTTP %d", code)
	}
	if ids := optionIDs(withPeople); ids[0] != "shl-posko-1" {
		t.Fatalf("the posko stays first for a group of 100 and carries the capacity warning: %v", ids)
	}
	for _, o := range withPeople.Options {
		if o.Destination.ID == "shl-posko-1" && !slices.Contains(o.Warnings, "Kapasitas 50 orang mungkin tidak cukup untuk 100 orang.") {
			t.Fatalf("posko: %+v", o)
		}
	}

	if code := ts.call("GET", routeBase+"?lat=-7.62&lng=110.42&heading=360&people=10&needs=power", nil, nil, &behind); code != http.StatusOK || len(behind.Options) != 3 {
		t.Fatalf("combined: HTTP %d %+v", code, behind)
	}
	for _, o := range behind.Options {
		if o.Destination.Lat < -7.62 && !slices.Contains(o.Warnings, "Tujuan ada di belakang arah jalanmu.") {
			t.Fatalf("a destination to the south is behind a northbound course: %+v", o)
		}
	}
}

type syncBuffer struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (b *syncBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.Write(p)
}

func (b *syncBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

func TestRouteAdviceNeverLogsLocationOrProfile(t *testing.T) {
	var logs syncBuffer
	logger := slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{
		Level: slog.LevelDebug,
		ReplaceAttr: func(_ []string, a slog.Attr) slog.Attr {
			if a.Key == slog.TimeKey {
				return slog.Attr{}
			}
			return a
		},
	}))
	fake := fakeValhallaServer(t)
	query := "?lat=-7.6234&lng=110.4271&mode=pedestrian&people=173&needs=medical,accessible,water&heading=271.5"
	run := func(ts *testServer, wantStatus int) {
		var out routing.Advice
		if code := ts.call("GET", routeBase+query, nil, nil, &out); code != wantStatus {
			t.Fatalf("HTTP %d, want %d", code, wantStatus)
		}
		ts.call("GET", routeBase+"?lat=-7.6234&lng=110.4271&people=173&needs=wifi&heading=271.5", nil, nil, nil)
		ts.call("GET", routeBase+"?lat=-7.6234&lng=110.4271&people=173&needs=water&heading=999", nil, nil, nil)
		ts.Close()
	}
	up := newTestServer(t, false, func(d *Deps) {
		d.Log = logger
		d.Route = routing.NewAdvisor(community.NewStore(d.DB, d.Regions), closures.NewStore(d.DB, d.Regions), routing.NewClient(fake.URL))
	})
	run(up, http.StatusOK)
	dead := httptest.NewServer(http.NotFoundHandler())
	deadURL := dead.URL
	dead.Close()
	down := newTestServer(t, false, func(d *Deps) {
		d.Log = logger
		d.Route = routing.NewAdvisor(community.NewStore(d.DB, d.Regions), closures.NewStore(d.DB, d.Regions), routing.NewClient(deadURL))
	})
	run(down, http.StatusServiceUnavailable)

	out := logs.String()
	if !strings.Contains(out, "route-advice") || !strings.Contains(out, "route advice upstream") {
		t.Fatalf("setup: the requests and the upstream failure must have been logged:\n%s", out)
	}
	for _, secret := range []string{
		"-7.6234", "110.4271", "7.6234", "110.4271", "173", "medical", "accessible", "271.5", "999", "wifi",
		"people", "needs", "heading", "lat=", "lng=", "pedestrian",
	} {
		if strings.Contains(out, secret) {
			t.Errorf("log output contains %q:\n%s", secret, out)
		}
	}
}
