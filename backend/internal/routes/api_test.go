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
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/seal"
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
	dataDir := "../../data"
	if withTiles {
		dataDir = t.TempDir()
		copyDir(t, "../../data/regions", filepath.Join(dataDir, "regions"))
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
	sl, _ := seal.New(make([]byte, 32))
	_, sk, _ := ed25519.GenerateKey(nil)
	as := alerts.NewStore(db, sk)

	deps := Deps{
		DB:      db,
		Log:     slog.New(slog.DiscardHandler),
		Regions: regions,
		Auth:    auth.New(db),
		Groups:  groups.NewService(db, sl),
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

	// No snapshot yet: 503, never 401 or 403.
	if code := ts.call(http.MethodGet, "/api/magma/status", nil, nil, nil); code != http.StatusServiceUnavailable {
		t.Errorf("status without signature: HTTP %d, want 503", code)
	}
	if code := ts.call(http.MethodGet, "/api/alerts", nil, nil, nil); code != http.StatusOK {
		t.Errorf("alerts without signature: HTTP %d, want 200", code)
	}

	// Detailed VAR reports stay limited to MAGMA_ALLOWED_DEVICE_IDS.
	if code := ts.call(http.MethodGet, "/api/magma/var/MER", nil, nil, nil); code != http.StatusUnauthorized {
		t.Errorf("VAR without signature: HTTP %d, want 401", code)
	}
	if code := ts.call(http.MethodGet, "/api/magma/var/MER", nil, unapproved, nil); code != http.StatusForbidden {
		t.Errorf("VAR from unapproved device: HTTP %d, want 403", code)
	}
}

func TestGroupFlowOverHTTP(t *testing.T) {
	ts := newTestServer(t, false)
	ka, _ := ts.newDevice()
	kb, _ := ts.newDevice()
	kc, c := ts.newDevice()

	if code := ts.call("GET", "/api/groups", nil, nil, nil); code != 401 {
		t.Fatalf("unsigned: %d", code)
	}

	var g groups.Group
	if code := ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga", "display_name": "Ayah"}, ka, &g); code != 201 {
		t.Fatalf("create: %d", code)
	}

	var inv struct {
		Code string `json:"code"`
	}
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, ka, &inv)
	if len(inv.Code) != 8 {
		t.Fatalf("invite = %+v", inv)
	}

	var apiErr struct {
		Error string `json:"error"`
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": "ZZZZZZZZ"}, kb, &apiErr); code != 403 || apiErr.Error != "invalid_code" {
		t.Fatalf("wrong code: %d %+v", code, apiErr)
	}
	for _, k := range []*ecdsa.PrivateKey{kb, kc} {
		if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": inv.Code}, k, &g); code != 200 {
			t.Fatalf("join: %d", code)
		}
	}
	if len(g.Members) != 3 {
		t.Fatalf("members = %d", len(g.Members))
	}

	var kr groups.KickResult
	ts.call("POST", "/api/groups/"+g.ID+"/kick/"+c, nil, ka, &kr)
	if kr.Kicked || kr.Needed != 2 {
		t.Fatalf("first vote: %+v", kr)
	}
	ts.call("POST", "/api/groups/"+g.ID+"/kick/"+c, nil, kb, &kr)
	if !kr.Kicked {
		t.Fatalf("second vote: %+v", kr)
	}
	if code := ts.call("GET", "/api/groups/"+g.ID, nil, kc, nil); code != 404 {
		t.Fatalf("kicked member still sees group: %d", code)
	}

	var ev struct {
		Events []groups.Event `json:"events"`
	}
	ts.call("GET", "/api/groups/"+g.ID+"/events", nil, kb, &ev)
	if last := ev.Events[len(ev.Events)-1]; last.Type != "kick" || last.Target != c {
		t.Fatalf("events = %+v", ev.Events)
	}

	if code := ts.call("PATCH", "/api/groups/"+g.ID+"/me", map[string]string{"display_name": "Bunda"}, kb, nil); code != 204 {
		t.Fatalf("rename: %d", code)
	}
	if code := ts.call("POST", "/api/groups/"+g.ID+"/leave", nil, kb, nil); code != 204 {
		t.Fatalf("leave: %d", code)
	}
	var mine struct {
		Groups []groups.Summary `json:"groups"`
	}
	ts.call("GET", "/api/groups", nil, ka, &mine)
	if len(mine.Groups) != 1 || mine.Groups[0].MemberCount != 1 {
		t.Fatalf("mine = %+v", mine)
	}
}

func TestJoinRateLimit(t *testing.T) {
	ts := newTestServer(t, false)
	k, _ := ts.newDevice()
	for range 10 {
		ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAAAA"}, k, nil)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAAAA"}, k, nil); code != 429 {
		t.Fatalf("11th join attempt: %d, want 429", code)
	}
}
