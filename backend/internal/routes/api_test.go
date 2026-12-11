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
		Code       string  `json:"code"`
		CodeMode   string  `json:"code_mode"`
		ValidUntil *string `json:"valid_until"`
	}
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, ka, &inv)
	if len(inv.Code) != 6 || inv.CodeMode != "rotating" || inv.ValidUntil == nil || g.CodeMode != "rotating" {
		t.Fatalf("invite = %+v group mode = %q", inv, g.CodeMode)
	}

	var apiErr struct {
		Error string `json:"error"`
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": "ZZZZZZ"}, kb, &apiErr); code != 403 || apiErr.Error != "invalid_code" {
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
	if kr.Kicked || kr.Needed != 2 || kr.Votes != 1 {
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
		ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAA"}, k, nil)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAA"}, k, nil); code != 429 {
		t.Fatalf("11th join attempt: %d, want 429", code)
	}
}

func TestJoinRateLimitPerIP(t *testing.T) {
	ts := newTestServer(t, false)
	for i := range 30 {
		k, _ := ts.newDevice()
		if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAA"}, k, nil); code == 429 {
			t.Fatalf("attempt %d from a fresh device was limited too early", i+1)
		}
	}
	k, _ := ts.newDevice()
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": "abc", "code": "AAAAAA"}, k, nil); code != 429 {
		t.Fatalf("31st attempt from one IP: %d, want 429", code)
	}
}

func TestGroupFixedCodeOverHTTP(t *testing.T) {
	ts := newTestServer(t, false)
	ka, _ := ts.newDevice()
	kb, _ := ts.newDevice()
	kc, _ := ts.newDevice()
	var apiErr struct {
		Error string `json:"error"`
	}

	for _, bad := range []string{"ABC23", "ABC2345", "ABCDE0", "ABCDEI", "ABC-23"} {
		apiErr.Error = ""
		if code := ts.call("POST", "/api/groups", map[string]string{"name": "K", "code": bad}, ka, &apiErr); code != 400 || apiErr.Error != "invalid_code_format" {
			t.Fatalf("create with code %q: %d %+v", bad, code, apiErr)
		}
	}
	var g groups.Group
	if code := ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga", "code": "ab c234"}, ka, &g); code != 201 || g.CodeMode != "fixed" {
		t.Fatalf("create with fixed code: %d %+v", code, g)
	}
	if raw := strings.ToUpper(mustJSON(t, g)); strings.Contains(raw, "ABC234") {
		t.Fatalf("group response must not carry the code: %s", raw)
	}

	var inv map[string]any
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, ka, &inv)
	if inv["code"] != "ABC234" || inv["code_mode"] != "fixed" {
		t.Fatalf("invite = %v", inv)
	}
	if _, has := inv["valid_until"]; has {
		t.Fatalf("a fixed code has no expiry: %v", inv)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": "abc-234"}, kb, &g); code != 200 || len(g.Members) != 2 {
		t.Fatalf("join by fixed code: %d", code)
	}

	var res struct {
		CodeMode string `json:"code_mode"`
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"code": "QRS456"}, kb, &res); code != 200 || res.CodeMode != "fixed" {
		t.Fatalf("change code: %d %+v", code, res)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"code": "bad"}, kb, &apiErr); code != 400 || apiErr.Error != "invalid_code_format" {
		t.Fatalf("bad code: %d %+v", code, apiErr)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"code": "QRS456"}, kc, nil); code != 404 {
		t.Fatalf("non-member: %d", code)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]any{}, ka, nil); code != 400 {
		t.Fatalf("empty body: %d", code)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"mode": "weird"}, ka, nil); code != 400 {
		t.Fatalf("unknown mode: %d", code)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"mode": "rotating", "code": "QRS456"}, ka, nil); code != 400 {
		t.Fatalf("rotating with a code: %d", code)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": "ABC234"}, kc, &apiErr); code != 403 || apiErr.Error != "invalid_code" {
		t.Fatalf("replaced code: %d %+v", code, apiErr)
	}

	if code := ts.call("PUT", "/api/groups/"+g.ID+"/invites", map[string]bool{"enabled": false}, ka, nil); code != 200 {
		t.Fatalf("invites off: %d", code)
	}
	if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": "QRS456"}, kc, &apiErr); code != 403 || apiErr.Error != "invites_disabled" {
		t.Fatalf("fixed code while invites off: %d %+v", code, apiErr)
	}
	ts.call("PUT", "/api/groups/"+g.ID+"/invites", map[string]bool{"enabled": true}, ka, nil)

	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"code": ""}, ka, &res); code != 200 || res.CodeMode != "rotating" {
		t.Fatalf("back to rotating: %d %+v", code, res)
	}
	inv = nil
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, ka, &inv)
	if inv["code_mode"] != "rotating" || inv["valid_until"] == nil || len(inv["code"].(string)) != 6 {
		t.Fatalf("rotating invite = %v", inv)
	}
	if code := ts.call("PUT", "/api/groups/"+g.ID+"/code", map[string]string{"mode": "rotating"}, ka, &res); code != 200 || res.CodeMode != "rotating" {
		t.Fatalf("mode rotating: %d %+v", code, res)
	}

	var ev struct {
		Events []groups.Event `json:"events"`
	}
	ts.call("GET", "/api/groups/"+g.ID+"/events", nil, ka, &ev)
	changes := 0
	for _, e := range ev.Events {
		if e.Type == "code_change" {
			changes++
		}
	}
	if changes != 2 || strings.Contains(strings.ToUpper(mustJSON(t, ev)), "QRS456") {
		t.Fatalf("code_change events = %d in %+v", changes, ev.Events)
	}
}

func TestGroupKickRuleOverHTTP(t *testing.T) {
	ts := newTestServer(t, false)
	ka, a := ts.newDevice()
	kb, b := ts.newDevice()
	kc, c := ts.newDevice()
	var g groups.Group
	ts.call("POST", "/api/groups", map[string]string{"name": "Keluarga"}, ka, &g)
	var inv struct {
		Code string `json:"code"`
	}
	ts.call("GET", "/api/groups/"+g.ID+"/invite", nil, ka, &inv)
	for _, k := range []*ecdsa.PrivateKey{kb, kc} {
		if code := ts.call("POST", "/api/groups/join", map[string]string{"group_id": g.ID, "code": inv.Code}, k, nil); code != 200 {
			t.Fatalf("join: %d", code)
		}
	}
	kick := func(k *ecdsa.PrivateKey, target string, out any) int {
		return ts.call("POST", "/api/groups/"+g.ID+"/kick/"+target, nil, k, out)
	}
	var apiErr struct {
		Error string `json:"error"`
	}

	if code := kick(kb, a, &apiErr); code != 403 || apiErr.Error != "nobody_older" {
		t.Fatalf("kicking the oldest member: %d %+v", code, apiErr)
	}
	if code := kick(kc, a, &apiErr); code != 403 || apiErr.Error != "nobody_older" {
		t.Fatalf("newest kicking the oldest: %d %+v", code, apiErr)
	}
	if code := kick(kc, b, &apiErr); code != 403 || apiErr.Error != "voter_not_older" {
		t.Fatalf("newer kicking older: %d %+v", code, apiErr)
	}
	if code := kick(ka, a, &apiErr); code != 400 || apiErr.Error != "cannot_kick_self" {
		t.Fatalf("self kick: %d %+v", code, apiErr)
	}

	var kr groups.KickResult
	if code := kick(ka, c, &kr); code != 200 || kr.Kicked || kr.Votes != 1 || kr.Needed != 2 {
		t.Fatalf("first older vote: %d %+v", code, kr)
	}

	kr = groups.KickResult{}
	if code := kick(ka, b, &kr); code != 200 || !kr.Kicked || kr.Needed != 1 {
		t.Fatalf("one older member: %d %+v", code, kr)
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
