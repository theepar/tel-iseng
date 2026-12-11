package auth

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/store"
)

func newDB(t *testing.T) *sql.DB {
	t.Helper()
	db, err := store.Open(context.Background(), filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { db.Close() })
	return db
}

func newKey(t *testing.T) *ecdsa.PrivateKey {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return k
}

func TestDeviceIDStableAndFormat(t *testing.T) {
	k := newKey(t)
	id := DeviceID(&k.PublicKey)
	if len(id) != 16 || id != DeviceID(&k.PublicKey) {
		t.Fatalf("bad id %q", id)
	}
	if DeviceID(&newKey(t).PublicKey) == id {
		t.Fatal("different keys must give different ids")
	}
}

func TestParsePublicKeyFormats(t *testing.T) {
	k := newKey(t)
	spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	sec1, _ := k.PublicKey.Bytes()
	for name, b := range map[string][]byte{"spki": spki, "sec1": sec1} {
		pub, err := ParsePublicKey(b)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if DeviceID(pub) != DeviceID(&k.PublicKey) {
			t.Fatalf("%s: id mismatch", name)
		}
	}
	if _, err := ParsePublicKey([]byte("junk")); err == nil {
		t.Fatal("junk must fail")
	}
}

type harness struct {
	a   *Auth
	h   http.Handler
	now time.Time
}

func newHarness(t *testing.T) *harness {
	h := &harness{now: time.Unix(1_765_436_400, 0)}
	h.a = New(newDB(t))
	h.a.Now = func() time.Time { return h.now }
	mux := http.NewServeMux()
	mux.HandleFunc("POST /register", h.a.Register)
	mux.Handle("POST /echo", h.a.Require(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(DeviceFrom(r.Context())))
	})))
	h.h = mux
	return h
}

func (h *harness) do(t *testing.T, path string, body []byte, k *ecdsa.PrivateKey, mutate func(*http.Request)) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest("POST", path, bytes.NewReader(body))
	if k != nil {
		if err := SignRequest(req, body, k, h.now); err != nil {
			t.Fatal(err)
		}
	}
	if mutate != nil {
		mutate(req)
	}
	rec := httptest.NewRecorder()
	h.h.ServeHTTP(rec, req)
	return rec
}

func registerBody(k *ecdsa.PrivateKey) []byte {
	spki, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	b, _ := json.Marshal(map[string]string{"public_key": base64.StdEncoding.EncodeToString(spki)})
	return b
}

func TestRegisterAndSignedRequest(t *testing.T) {
	h := newHarness(t)
	k := newKey(t)

	if rec := h.do(t, "/echo", []byte(`{}`), k, nil); rec.Code != 401 {
		t.Fatalf("unregistered: %d %s", rec.Code, rec.Body)
	}

	rec := h.do(t, "/register", registerBody(k), k, nil)
	if rec.Code != 200 {
		t.Fatalf("register: %d %s", rec.Code, rec.Body)
	}
	// Registering again is idempotent.
	if rec := h.do(t, "/register", registerBody(k), k, nil); rec.Code != 200 {
		t.Fatalf("re-register: %d %s", rec.Code, rec.Body)
	}

	rec = h.do(t, "/echo", []byte(`{"a":1}`), k, nil)
	if rec.Code != 200 || rec.Body.String() != DeviceID(&k.PublicKey) {
		t.Fatalf("echo: %d %s", rec.Code, rec.Body)
	}
}

func TestRegisterRejectsForeignKey(t *testing.T) {
	h := newHarness(t)
	victim, attacker := newKey(t), newKey(t)
	// Attacker signs a registration for the victim's public key.
	rec := h.do(t, "/register", registerBody(victim), attacker, nil)
	if rec.Code != 401 {
		t.Fatalf("want 401, got %d %s", rec.Code, rec.Body)
	}
}

func TestVerifyFailures(t *testing.T) {
	h := newHarness(t)
	k := newKey(t)
	h.do(t, "/register", registerBody(k), k, nil)

	cases := map[string]func(*http.Request){
		"tampered body": func(r *http.Request) { r.Body = http.NoBody },
		"no signature":  func(r *http.Request) { r.Header.Del(HeaderSignature) },
		"bad base64":    func(r *http.Request) { r.Header.Set(HeaderSignature, "!!!") },
		"old timestamp": func(r *http.Request) { r.Header.Set(HeaderTimestamp, "1000") },
		"other device":  func(r *http.Request) { r.Header.Set(HeaderDeviceID, "aaaaaaaaaaaaaaaa") },
	}
	for name, mutate := range cases {
		t.Run(name, func(t *testing.T) {
			if rec := h.do(t, "/echo", []byte(`{"x":1}`), k, mutate); rec.Code != 401 {
				t.Fatalf("want 401, got %d %s", rec.Code, rec.Body)
			}
		})
	}
}

func TestClockSkewAllowed(t *testing.T) {
	h := newHarness(t)
	k := newKey(t)
	h.do(t, "/register", registerBody(k), k, nil)

	body := []byte(`{}`)
	req := httptest.NewRequest("POST", "/echo", bytes.NewReader(body))
	SignRequest(req, body, k, h.now.Add(-4*time.Minute)) // phone clock 4 min behind
	rec := httptest.NewRecorder()
	h.h.ServeHTTP(rec, req)
	if rec.Code != 200 {
		t.Fatalf("4 min skew must pass: %d %s", rec.Code, rec.Body)
	}
}

func TestReplayRejected(t *testing.T) {
	h := newHarness(t)
	k := newKey(t)
	h.do(t, "/register", registerBody(k), k, nil)

	body := []byte(`{}`)
	req := httptest.NewRequest("POST", "/echo", bytes.NewReader(body))
	SignRequest(req, body, k, h.now)
	headers := req.Header.Clone()

	first := httptest.NewRecorder()
	h.h.ServeHTTP(first, req)
	if first.Code != 200 {
		t.Fatalf("first: %d", first.Code)
	}

	replay := httptest.NewRequest("POST", "/echo", bytes.NewReader(body))
	replay.Header = headers
	second := httptest.NewRecorder()
	h.h.ServeHTTP(second, replay)
	if second.Code != 409 {
		t.Fatalf("replay must be 409, got %d", second.Code)
	}
}

func TestPIN(t *testing.T) {
	hash, err := HashPIN("482913")
	if err != nil {
		t.Fatal(err)
	}
	if !VerifyPIN(hash, "482913") {
		t.Fatal("correct PIN must verify")
	}
	if VerifyPIN(hash, "000000") || VerifyPIN("garbage", "482913") || VerifyPIN("", "") {
		t.Fatal("wrong PIN or bad hash must fail")
	}
}
