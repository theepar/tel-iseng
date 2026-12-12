package routes

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/httpx"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

type testServer struct {
	*httptest.Server
	t      *testing.T
	alerts *alerts.Store
	sites  *community.Store
}

func newTestServer(t *testing.T, withTiles bool, configure ...func(*Deps)) *testServer {
	t.Helper()
	dataDir := "../testdata"
	if withTiles {
		dataDir = t.TempDir()
		copyDir(t, "../testdata/regions", filepath.Join(dataDir, "regions"))
		os.MkdirAll(filepath.Join(dataDir, "tiles"), 0o755)
		os.WriteFile(filepath.Join(dataDir, "tiles", "magelang-sleman.mbtiles"), bytes.Repeat([]byte("x"), 1000), 0o644)
	}
	regions, err := region.Load(dataDir)
	if err != nil {
		t.Fatal(err)
	}
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "s.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	_, sk, _ := ed25519.GenerateKey(nil)
	as := alerts.NewStore(db, sk)

	deps := Deps{
		DB:      db,
		Log:     slog.New(slog.DiscardHandler),
		Regions: regions,
		Auth:    auth.New(db),
		Alerts:  as,
		Version: "test",
	}
	for _, apply := range configure {
		apply(&deps)
	}
	ts := &testServer{Server: httptest.NewServer(New(deps)), t: t, alerts: as, sites: community.NewStore(db, regions)}
	t.Cleanup(ts.Close)
	return ts
}

func copyDir(t *testing.T, src, dst string) {
	t.Helper()
	err := filepath.WalkDir(src, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(src, path)
		target := filepath.Join(dst, rel)
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		b, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		return os.WriteFile(target, b, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
}

func (ts *testServer) call(method, path string, body any, key *ecdsa.PrivateKey, out any) int {
	ts.t.Helper()
	var raw []byte
	if body != nil {
		raw, _ = json.Marshal(body)
	}
	req, _ := http.NewRequest(method, ts.URL+path, bytes.NewReader(raw))
	if key != nil {
		if err := auth.SignRequest(req, raw, key, time.Now()); err != nil {
			ts.t.Fatal(err)
		}
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		ts.t.Fatal(err)
	}
	defer resp.Body.Close()
	if out != nil {
		b, _ := io.ReadAll(resp.Body)
		if len(b) > 0 {
			if err := json.Unmarshal(b, out); err != nil {
				ts.t.Fatalf("%s %s: decode %q: %v", method, path, b, err)
			}
		}
	}
	return resp.StatusCode
}

func (ts *testServer) newDevice() (*ecdsa.PrivateKey, string) {
	ts.t.Helper()
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	return k, ts.registerDevice(k)
}

func (ts *testServer) registerDevice(k *ecdsa.PrivateKey) string {
	ts.t.Helper()
	spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	var out struct {
		DeviceID string `json:"device_id"`
	}
	code := ts.call("POST", "/api/devices/register",
		map[string]string{"public_key": base64.StdEncoding.EncodeToString(spki)}, k, &out)
	if code != 200 || out.DeviceID == "" {
		ts.t.Fatalf("register: %d", code)
	}
	return out.DeviceID
}

func TestHealthAndRegions(t *testing.T) {
	ts := newTestServer(t, false)
	var health map[string]any
	if ts.call("GET", "/healthz", nil, nil, &health) != 200 || health["ok"] != true {
		t.Fatalf("health = %v", health)
	}

	var res struct {
		Regions []struct {
			Slug       string   `json:"slug"`
			Contains   bool     `json:"contains"`
			DistanceKm *float64 `json:"distance_km"`
		} `json:"regions"`
	}
	ts.call("GET", "/api/regions?lat=-7.6&lng=110.42", nil, nil, &res)
	if len(res.Regions) != 1 || !res.Regions[0].Contains || res.Regions[0].DistanceKm == nil {
		t.Fatalf("regions = %+v", res)
	}
}

func TestPackEndpoint(t *testing.T) {
	ts := newTestServer(t, false)
	var full region.Pack
	if code := ts.call("GET", "/api/pack/magelang-sleman", nil, nil, &full); code != 200 || !full.Changed || len(full.Shelters) == 0 {
		t.Fatalf("full pack: %d %+v", code, full)
	}
	var same region.Pack
	ts.call("GET", "/api/pack/magelang-sleman?since="+full.DataVersion, nil, nil, &same)
	if same.Changed || same.Region != nil || same.DataVersion != full.DataVersion {
		t.Fatalf("since same version: %+v", same)
	}
	if code := ts.call("GET", "/api/pack/nowhere", nil, nil, nil); code != 404 {
		t.Fatalf("unknown region: %d", code)
	}

	req, _ := http.NewRequest("GET", ts.URL+"/api/pack/magelang-sleman", nil)
	req.Header.Set("If-None-Match", `W/"`+full.DataVersion+`"`)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNotModified {
		t.Fatalf("If-None-Match with current version: %d, want 304", resp.StatusCode)
	}
	req.Header.Set("If-None-Match", `"stale"`)
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || strings.TrimPrefix(resp.Header.Get("ETag"), "W/") != `"`+full.DataVersion+`"` {
		t.Fatalf("stale ETag: %d etag=%q", resp.StatusCode, resp.Header.Get("ETag"))
	}
}

func TestTilesRangeDownload(t *testing.T) {
	ts := newTestServer(t, true)
	req, _ := http.NewRequest("GET", ts.URL+"/tiles/magelang-sleman.mbtiles", nil)
	req.Header.Set("Range", "bytes=900-")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent || len(b) != 100 {
		t.Fatalf("range: %d len=%d", resp.StatusCode, len(b))
	}
	for _, p := range []string{"/tiles/other.mbtiles", "/tiles/magelang-sleman.png", "/tiles/..%2Fs.db"} {
		if code := ts.call("GET", p, nil, nil, nil); code != 404 {
			t.Errorf("%s: %d, want 404", p, code)
		}
	}
}

func TestMagmaDisabled(t *testing.T) {
	ts := newTestServer(t, false)
	if code := ts.call("GET", "/api/magma/status", nil, nil, nil); code != 503 {
		t.Fatalf("status: %d", code)
	}
	if code := ts.call("GET", "/api/magma/var/m3r", nil, nil, nil); code != 400 {
		t.Fatalf("bad code: %d", code)
	}
}

func TestAlertsEndpoints(t *testing.T) {
	reader, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	ts := newTestServer(t, false, func(d *Deps) {
		d.MagmaAllowedDevices = map[string]struct{}{auth.DeviceID(&reader.PublicKey): {}}
	})
	ts.registerDevice(reader)
	ts.alerts.Add(context.Background(), alerts.Alert{Kind: "volcano_level", Code: "MER", From: 3, To: 4})

	var key struct {
		PublicKey string `json:"public_key"`
	}
	ts.call("GET", "/api/alerts/public-key", nil, nil, &key)
	var list struct {
		Alerts []alerts.Signed `json:"alerts"`
	}
	ts.call("GET", "/api/alerts?after=0", nil, reader, &list)
	if len(list.Alerts) != 1 {
		t.Fatalf("alerts = %+v", list)
	}
	if a, ok := alerts.Verify(key.PublicKey, list.Alerts[0]); !ok || a.To != 4 {
		t.Fatal("alert must verify with the published key")
	}
	ts.call("GET", "/api/alerts?after=1", nil, reader, &list)
	if len(list.Alerts) != 0 {
		t.Fatal("after=last must be empty")
	}
}

func TestMagmaStatusAndAlertsArePublic(t *testing.T) {
	ts := newTestServer(t, false, func(d *Deps) {
		d.Magma = &magma.Aggregator{Cache: magma.NewCache(d.DB), Now: time.Now}
	})
	unapproved, _ := ts.newDevice()

	if code := ts.call(http.MethodGet, "/api/magma/status", nil, nil, nil); code != http.StatusServiceUnavailable {
		t.Errorf("status without signature: HTTP %d, want 503", code)
	}
	if code := ts.call(http.MethodGet, "/api/alerts", nil, nil, nil); code != http.StatusOK {
		t.Errorf("alerts without signature: HTTP %d, want 200", code)
	}

	if code := ts.call(http.MethodGet, "/api/magma/var/MER", nil, nil, nil); code != http.StatusUnauthorized {
		t.Errorf("VAR without signature: HTTP %d, want 401", code)
	}
	if code := ts.call(http.MethodGet, "/api/magma/var/MER", nil, unapproved, nil); code != http.StatusForbidden {
		t.Errorf("VAR from unapproved device: HTTP %d, want 403", code)
	}
}

func mustJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestRegisterIsLimitedPerIP(t *testing.T) {
	ts := newTestServer(t, false)
	register := func() *http.Response {
		k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
		raw, _ := json.Marshal(map[string]string{"public_key": base64.StdEncoding.EncodeToString(spki)})
		req, _ := http.NewRequest("POST", ts.URL+"/api/devices/register", bytes.NewReader(raw))
		if err := auth.SignRequest(req, raw, k, time.Now()); err != nil {
			t.Fatal(err)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp
	}
	for i := 0; i < RegisterPerIPPerHour; i++ {
		if resp := register(); resp.StatusCode != http.StatusOK {
			t.Fatalf("registration %d: HTTP %d", i, resp.StatusCode)
		}
	}
	resp := register()
	if resp.StatusCode != http.StatusTooManyRequests || resp.Header.Get("Retry-After") == "" {
		t.Fatalf("registration over the per-IP limit: HTTP %d, Retry-After %q", resp.StatusCode, resp.Header.Get("Retry-After"))
	}
}

func TestRegisterLimitUsesRealClientIP(t *testing.T) {
	ts := newTestServer(t, false, func(d *Deps) {
		d.TrustProxy, _ = httpx.ParseProxies(true, "")
	})
	register := func(client string) int {
		k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
		raw, _ := json.Marshal(map[string]string{"public_key": base64.StdEncoding.EncodeToString(spki)})
		req, _ := http.NewRequest("POST", ts.URL+"/api/devices/register", bytes.NewReader(raw))
		req.Header.Set("CF-Connecting-IP", client)
		if err := auth.SignRequest(req, raw, k, time.Now()); err != nil {
			t.Fatal(err)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	for i := 0; i < RegisterPerIPPerHour; i++ {
		if code := register("198.51.100.1"); code != http.StatusOK {
			t.Fatalf("registration %d: HTTP %d", i, code)
		}
	}
	if code := register("198.51.100.1"); code != http.StatusTooManyRequests {
		t.Fatalf("over the per-IP limit: HTTP %d", code)
	}
	if code := register("203.0.113.1"); code != http.StatusOK {
		t.Fatalf("another client IP must have its own budget: HTTP %d", code)
	}
}

func TestSignedRequestsAreLimitedPerDevice(t *testing.T) {
	ts := newTestServer(t, false)
	key, _ := ts.newDevice()
	for i := 0; i < SignedPerDevicePerMinute; i++ {
		if code := ts.call("GET", "/api/poskos/mine", nil, key, nil); code != http.StatusOK {
			t.Fatalf("request %d: HTTP %d", i, code)
		}
	}
	if code := ts.call("GET", "/api/poskos/mine", nil, key, nil); code != http.StatusTooManyRequests {
		t.Fatalf("over the per-device limit: HTTP %d", code)
	}
	other, _ := ts.newDevice()
	if code := ts.call("GET", "/api/poskos/mine", nil, other, nil); code != http.StatusOK {
		t.Fatalf("another device must have its own budget: HTTP %d", code)
	}
}

func TestCriticalReadsSkipFloodGuard(t *testing.T) {
	for _, tc := range []struct {
		method, path string
		want         bool
	}{
		{"GET", "/api/regions/magelang-sleman/sync", true},
		{"GET", "/api/regions/magelang-sleman/hazard-check", true},
		{"GET", "/api/alerts", true},
		{"GET", "/api/alerts/public-key", true},
		{"GET", "/api/pack/magelang-sleman", true},
		{"GET", "/tiles/magelang-sleman.mbtiles", true},
		{"GET", "/api/magma/status", true},
		{"GET", "/healthz", true},
		{"GET", "/api/regions", true},
		{"GET", "/api/regions/magelang-sleman/route-advice", false},
		{"GET", "/api/alertsx", false},
		{"POST", "/api/regions/magelang-sleman/sync", false},
		{"POST", "/api/devices/register", false},
	} {
		req := httptest.NewRequest(tc.method, tc.path, nil)
		if got := isCriticalRead(req); got != tc.want {
			t.Errorf("%s %s: critical=%v, want %v", tc.method, tc.path, got, tc.want)
		}
	}
}
