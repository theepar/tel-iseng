package magma

import (
	"context"
	"crypto/ed25519"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

type fakeMagma struct {
	mu        sync.Mutex
	logins    int
	loginCode int
	dataCode  int
	dataCalls []time.Time
	now       func() time.Time
	down      bool
	merLevel  int
	quakeID   string
}

func (f *fakeMagma) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/login/stakeholder", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		query := r.URL.Query()
		f.logins++
		if f.loginCode == http.StatusTooManyRequests {
			w.Header().Set("Retry-After", "7200")
		}
		if f.loginCode != 0 {
			w.WriteHeader(f.loginCode)
			return
		}
		if query.Get("app_id") != "app" || query.Get("secret_key") != "secret" {
			w.WriteHeader(401)
			return
		}
		json.NewEncoder(w).Encode(map[string]any{
			"success": true,
			"data":    map[string]any{"token": "tok-1", "expired_at": "2099-01-01T00:00:00Z"},
		})
	})
	auth := func(next http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			f.mu.Lock()
			f.dataCalls = append(f.dataCalls, f.now())
			down, dataCode := f.down, f.dataCode
			f.mu.Unlock()
			if dataCode == http.StatusTooManyRequests {
				w.Header().Set("Retry-After", "90")
				w.WriteHeader(dataCode)
				return
			}
			if down {
				w.WriteHeader(503)
				return
			}
			if token := r.Header.Get("Authorization"); token != "Bearer tok-1" && !strings.HasSuffix(token, ".test") {
				w.WriteHeader(401)
				return
			}
			next(w, r)
		}
	}
	mux.HandleFunc("GET /api/v2/volcano/list", auth(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		lvl := f.merLevel
		f.mu.Unlock()
		fmt.Fprintf(w, `[
			{"ga_code":"MER","ga_nama_gapi":"Merapi","ga_status":%d,"since":{"date":"2026-12-10"},"ga_lat_gapi":-7.5407,"ga_lon_gapi":110.4457},
			{"ga_code":"SEM","ga_nama_gapi":"Semeru","ga_status":3,"ga_lat_gapi":-8.1077,"ga_lon_gapi":112.9224},
			{"ga_code":"TAN","ga_nama_gapi":"Tangkuban Parahu","ga_status":1}
		]`, lvl)
	}))
	mux.HandleFunc("GET /api/v2/volcano/var/{code}", auth(func(w http.ResponseWriter, r *http.Request) {
		rek := map[string]string{
			"MER": "Masyarakat agar tidak beraktivitas dalam radius 3 km dan sektor selatan radius 7 km dari puncak.",
			"SEM": "Tidak beraktivitas dalam radius 5 km dari kawah.",
		}[r.PathValue("code")]
		json.NewEncoder(w).Encode(map[string]any{"data": []any{map[string]any{
			"gunung_api":       map[string]any{"nama": r.PathValue("code"), "status": 3},
			"laporan_terakhir": map[string]any{"rekomendasi": rek},
		}}})
	}))
	mux.HandleFunc("GET /api/v2/volcano/ven/latest", auth(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, `{"data":{"id":"ven-1","code_ga":"SEM","iso_datetime":"2026-12-11T06:00:00+07:00","rekomendasi":"r"}}`)
	}))
	mux.HandleFunc("GET /api/v2/earthquake-tsunami/latest", auth(func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		id := f.quakeID
		f.mu.Unlock()
		io.WriteString(w, `{"data":{"id":"`+id+`","local_datetime":"2026-12-11 05:00:00","magnitude":5.2,"kedalaman":10,
			"latitude":-8.2,"longitude":110.1,"berpotensi_tsunami":false}}`)
	}))
	mux.HandleFunc("GET /api/v2/ground-movement/latest", auth(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, `{"data":{"laporan":{"id":"gm-1","iso_datetime":"2026-12-09T00:00:00+07:00"},
			"rekomendasi":["First recommendation","Second recommendation"]}}`)
	}))
	return mux
}

type env struct {
	db   *sql.DB
	fake *fakeMagma
	srv  *httptest.Server
	now  time.Time
}

func newEnv(t *testing.T) *env {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "m.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	e := &env{db: db, fake: &fakeMagma{merLevel: 2, quakeID: "eq-1"}, now: time.Unix(1_765_436_400, 0)}
	e.fake.now = e.clock
	e.srv = httptest.NewServer(e.fake.handler())
	t.Cleanup(e.srv.Close)
	return e
}

func (e *env) clock() time.Time { return e.now }

func (e *env) client() *Client {
	cache := NewCache(e.db)
	cache.Now = e.clock
	c := NewClient(e.srv.URL, "app", "secret", cache)
	c.Now = e.clock
	c.wait = func(ctx context.Context, delay time.Duration) error {
		e.now = e.now.Add(delay)
		return ctx.Err()
	}
	return c
}

func (e *env) aggregator() *Aggregator {
	c := e.client()
	return &Aggregator{API: c, Cache: c.Cache, Log: slog.New(slog.DiscardHandler), Now: e.clock, RegionCodes: []string{"MER"}}
}

var ctx = context.Background()

func TestTokenPersistedAcrossRestarts(t *testing.T) {
	e := newEnv(t)
	if _, err := e.client().Get(ctx, pathVolcanoList, nil); err != nil {
		t.Fatal(err)
	}

	if _, err := e.client().Get(ctx, pathVolcanoList, nil); err != nil {
		t.Fatal(err)
	}
	if e.fake.logins != 1 {
		t.Fatalf("logins = %d, want 1", e.fake.logins)
	}
}

func TestLoginRateLimitRespected(t *testing.T) {
	e := newEnv(t)
	e.fake.loginCode = 429
	c := e.client()
	if _, err := c.Get(ctx, pathVolcanoList, nil); err != ErrLoginBlocked {
		t.Fatalf("want ErrLoginBlocked, got %v", err)
	}

	e.fake.loginCode = 0
	e.now = e.now.Add(30 * time.Minute)
	if _, err := c.Get(ctx, pathVolcanoList, nil); err != ErrLoginBlocked {
		t.Fatalf("still blocked: %v", err)
	}
	if e.fake.logins != 1 {
		t.Fatal("must not login while blocked")
	}
	e.now = e.now.Add(91 * time.Minute)
	if _, err := c.Get(ctx, pathVolcanoList, nil); err != nil {
		t.Fatalf("after Retry-After: %v", err)
	}
}

func TestNoSecondLoginWithinHour(t *testing.T) {
	e := newEnv(t)
	c := e.client()
	c.Get(ctx, pathVolcanoList, nil)

	c.Cache.Delete(ctx, keyToken)
	if _, err := c.Get(ctx, pathVolcanoList, nil); err != ErrLoginBlocked {
		t.Fatalf("want ErrLoginBlocked, got %v", err)
	}
	if e.fake.logins != 1 {
		t.Fatalf("logins = %d", e.fake.logins)
	}
}

func TestFailedLoginReservesHourAcrossRestart(t *testing.T) {
	e := newEnv(t)
	e.fake.loginCode = http.StatusUnauthorized
	if _, err := e.client().Get(ctx, pathVolcanoList, nil); err == nil {
		t.Fatal("expected login failure")
	}
	e.now = e.now.Add(59 * time.Minute)
	if _, err := e.client().Get(ctx, pathVolcanoList, nil); err != ErrLoginBlocked {
		t.Fatalf("want ErrLoginBlocked, got %v", err)
	}
	if e.fake.logins != 1 {
		t.Fatalf("logins = %d, want 1", e.fake.logins)
	}
}

func TestImportedTokenAndDataCooldownAcrossRestart(t *testing.T) {
	e := newEnv(t)
	c := e.client()
	payload := fmt.Sprintf(`{"iat":%d,"exp":%d}`, e.now.Unix(), e.now.Add(2*time.Hour).Unix())
	token := "header." + base64.RawURLEncoding.EncodeToString([]byte(payload)) + ".test"
	if err := c.Cache.ImportToken(ctx, token); err != nil {
		t.Fatal(err)
	}
	c.AppID, c.SecretKey = "", ""
	if _, err := c.Get(ctx, pathVolcanoList, nil); err != nil {
		t.Fatal(err)
	}
	e.fake.dataCode = http.StatusTooManyRequests
	if _, err := e.client().Get(ctx, pathVenLatest, nil); err != ErrDataBlocked {
		t.Fatalf("want ErrDataBlocked, got %v", err)
	}
	if len(e.fake.dataCalls) != 2 || e.fake.dataCalls[1].Sub(e.fake.dataCalls[0]) < dataInterval {
		t.Fatalf("data requests issued too close together: %v", e.fake.dataCalls)
	}
	e.fake.dataCode = 0
	e.now = e.now.Add(89 * time.Second)
	if _, err := e.client().Get(ctx, pathVenLatest, nil); err != ErrDataBlocked {
		t.Fatalf("want persisted data cooldown, got %v", err)
	}
	e.now = e.now.Add(time.Second)
	if _, err := e.client().Get(ctx, pathVenLatest, nil); err != nil {
		t.Fatal(err)
	}
	if len(e.fake.dataCalls) != 3 || e.fake.logins != 0 {
		t.Fatalf("data calls = %d, logins = %d", len(e.fake.dataCalls), e.fake.logins)
	}
}

func TestStatusAggregation(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	if _, err := a.refresh(ctx); err != nil {
		t.Fatal(err)
	}
	st, err := a.Status(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if st.Source != Source || st.Stale || st.Partial {
		t.Fatalf("flags: %+v", st)
	}
	if len(st.VolcanoLevels) != 2 {
		t.Fatalf("want MER (region) + SEM (level 3), got %+v", st.VolcanoLevels)
	}
	sem, mer := st.VolcanoLevels[0], st.VolcanoLevels[1]
	if sem.Code != "SEM" || sem.Level != 3 || sem.Status != "Siaga" || *sem.DangerRadiusKm != 5 {
		t.Fatalf("SEM = %+v", sem)
	}
	if mer.Code != "MER" || mer.Level != 2 || mer.DangerRadiusKm == nil || *mer.DangerRadiusKm != 7 || mer.Lat == nil || *mer.Lat != -7.5407 || mer.Since != "2026-12-10" {
		t.Fatalf("MER = %+v", mer)
	}
	q := st.LatestEarthquake
	if q == nil || q.ID != "eq-1" || *q.Magnitude != 5.2 || q.BerpotensiTsunami {
		t.Fatalf("quake = %+v", q)
	}
	if st.LatestEruption == nil || st.LatestEruption.ID != "ven-1" || st.LatestEruption.Code != "SEM" {
		t.Fatalf("eruption = %+v", st.LatestEruption)
	}
	if g := st.LatestGroundMovement; g == nil || g.ID != "gm-1" || g.Rekomendasi != "First recommendation\nSecond recommendation" {
		t.Fatalf("ground movement = %+v", g)
	}
	before := len(e.fake.dataCalls)
	if _, err := e.aggregator().refresh(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := a.Status(ctx); err != nil || len(e.fake.dataCalls) != before {
		t.Fatal("reads and restarts must reuse the saved snapshot")
	}
}

func TestStatusServesStaleWhenMagmaDown(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	if _, err := a.refresh(ctx); err != nil {
		t.Fatal(err)
	}
	e.fake.down = true
	e.now = e.now.Add(10 * time.Minute)
	st, err := a.Status(ctx)
	if err != nil || !st.Stale {
		t.Fatalf("want stale data, got %+v %v", st, err)
	}

	e.now = e.now.Add(Retain)
	if _, err := a.Status(ctx); err == nil {
		t.Fatal("expired data must not be served")
	}
}

func TestPollCreatesSignedAlerts(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	_, priv, _ := ed25519.GenerateKey(nil)
	as := alerts.NewStore(e.db, priv)
	as.Now = e.clock

	if err := a.PollOnce(ctx, as); err != nil {
		t.Fatal(err)
	}
	if list, _ := as.List(ctx, 0); len(list) != 0 {
		t.Fatal("first poll must not alert")
	}

	e.fake.merLevel = 4
	e.fake.quakeID = "eq-2"
	e.now = e.now.Add(3 * time.Minute)
	if err := a.PollOnce(ctx, as); err != nil {
		t.Fatal(err)
	}
	list, _ := as.List(ctx, 0)
	if len(list) != 2 {
		t.Fatalf("want 2 alerts, got %d", len(list))
	}
	kinds := map[string]*alerts.Alert{}
	for _, sa := range list {
		al, ok := alerts.Verify(as.PublicKey(), sa)
		if !ok {
			t.Fatal("alert signature must verify")
		}
		kinds[al.Kind] = al
		if len(sa.Payload)+len(sa.Sig) > 400 {
			t.Errorf("alert too big for a mesh packet: %d", len(sa.Payload)+len(sa.Sig))
		}
	}
	v := kinds["volcano_level"]
	if v == nil || v.Code != "MER" || v.From != 2 || v.To != 4 {
		t.Fatalf("volcano alert = %+v", v)
	}
	if kinds["earthquake"] == nil {
		t.Fatal("missing earthquake alert")
	}
}

func TestVerifyRejectsTamperedAlert(t *testing.T) {
	e := newEnv(t)
	_, priv, _ := ed25519.GenerateKey(nil)
	as := alerts.NewStore(e.db, priv)
	sa, _ := as.Add(ctx, alerts.Alert{Kind: "volcano_level", Code: "MER", From: 3, To: 4})

	tampered := *sa
	tampered.Payload = sa.Payload[:len(sa.Payload)-4] + "AAAA"
	if _, ok := alerts.Verify(as.PublicKey(), tampered); ok {
		t.Fatal("tampered payload must fail")
	}
	otherPub, _, _ := ed25519.GenerateKey(nil)
	if _, ok := alerts.Verify(base64.StdEncoding.EncodeToString(otherPub), *sa); ok {
		t.Fatal("wrong key must fail")
	}
}

func TestParseLevel(t *testing.T) {
	cases := map[any]int{
		json.Number("4"): 4, float64(2): 2, "Level III (Siaga)": 3, "IV": 4, "Waspada": 2,
		"level 1": 1, "Normal": 1, "": 0, "unknown": 0, json.Number("9"): 0,
	}
	for in, want := range cases {
		if got := parseLevel(in); got != want {
			t.Errorf("parseLevel(%v) = %d, want %d", in, got, want)
		}
	}
}

func TestPurgeKeepsToken(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	if _, err := a.refresh(ctx); err != nil {
		t.Fatal(err)
	}
	n, err := a.Cache.PurgeData(ctx)
	if err != nil || n == 0 {
		t.Fatalf("purge: %d %v", n, err)
	}
	if st := a.Previous(ctx); st != nil {
		t.Fatal("status must be gone")
	}
	if e, _ := a.Cache.Get(ctx, keyToken); e == nil {
		t.Fatal("token must survive the purge")
	}
}

func TestPollTickRefreshesEveryInterval(t *testing.T) {
	e := newEnv(t)
	a := e.aggregator()
	a.PollEvery = 3 * time.Minute
	start := e.now.Add(500 * time.Millisecond)
	e.now = start
	if st, err := a.refresh(ctx); err != nil || st == nil {
		t.Fatalf("first poll: %+v %v", st, err)
	}

	e.now = start.Add(time.Minute)
	if st, err := a.refresh(ctx); err != nil || st != nil {
		t.Fatalf("early poll must be skipped: %+v %v", st, err)
	}

	e.now = start.Add(a.PollEvery - 100*time.Millisecond)
	if st, err := a.refresh(ctx); err != nil || st == nil {
		t.Fatalf("next tick must refresh: %+v %v", st, err)
	}
}
