package main

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func captureStdout(t *testing.T, fn func()) string {
	t.Helper()
	original := os.Stdout
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	os.Stdout = w
	defer func() { os.Stdout = original }()
	fn()
	w.Close()
	out, _ := io.ReadAll(r)
	return string(out)
}

func TestKeygenPrintsAUsableSigningKey(t *testing.T) {
	out := captureStdout(t, func() {
		if err := keygen(); err != nil {
			t.Error(err)
		}
	})
	var seed, pub string
	for _, line := range strings.Split(out, "\n") {
		if v, ok := strings.CutPrefix(line, "SIGNING_KEY="); ok {
			seed = v
		}
		if v, ok := strings.CutPrefix(line, "# ALERT_PUBLIC_KEY="); ok {
			pub = v
		}
	}
	raw, err := base64.StdEncoding.DecodeString(seed)
	if err != nil || len(raw) != ed25519.SeedSize {
		t.Fatalf("bad seed %q: %v", seed, err)
	}
	want := ed25519.NewKeyFromSeed(raw).Public().(ed25519.PublicKey)
	if pub != base64.StdEncoding.EncodeToString(want) {
		t.Fatal("public key does not match the seed")
	}
}

func TestCheckDataReportsEveryRegion(t *testing.T) {
	t.Setenv("DATA_DIR", "../../data")
	out := captureStdout(t, func() {
		if err := checkData(); err != nil {
			t.Error(err)
		}
	})
	if !strings.Contains(out, "magelang-sleman") || !strings.Contains(out, "version=") {
		t.Fatalf("unexpected report: %q", out)
	}
}

func TestCheckDataFailsOnAMissingDirectory(t *testing.T) {
	t.Setenv("DATA_DIR", t.TempDir()+"/nope")
	if err := checkData(); err == nil {
		t.Fatal("expected an error")
	}
}

func TestHealthcheckFollowsTheHealthzStatus(t *testing.T) {
	status := http.StatusOK
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/healthz" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		w.WriteHeader(status)
	}))
	defer server.Close()
	_, port, _ := net.SplitHostPort(strings.TrimPrefix(server.URL, "http://"))
	t.Setenv("ADDR", "0.0.0.0:"+port)
	if err := healthcheck(); err != nil {
		t.Fatal(err)
	}
	status = http.StatusServiceUnavailable
	if err := healthcheck(); err == nil || !strings.Contains(err.Error(), "503") {
		t.Fatalf("expected a 503 error, got %v", err)
	}
}

func TestHealthcheckRejectsABadAddress(t *testing.T) {
	t.Setenv("ADDR", "not-an-address")
	if err := healthcheck(); err == nil {
		t.Fatal("expected an error")
	}
}

func TestImportMagmaTokenRefusesOversizedInput(t *testing.T) {
	err := importMagmaToken(bytes.NewReader(bytes.Repeat([]byte("a"), 9000)))
	if err == nil || !strings.Contains(err.Error(), "maximum length") {
		t.Fatalf("expected a length error, got %v", err)
	}
}
