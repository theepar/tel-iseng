package httpx

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestClientIPFromTrustedProxy(t *testing.T) {
	loopback, _ := ParseProxies(true, "")
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "127.0.0.1:8080"
	req.Header.Set("X-Forwarded-For", "2001:db8::5")
	if got := ClientIP(req, loopback); got != "2001:db8::5" {
		t.Fatalf("client IP = %q", got)
	}
	if got := ClientIP(req, nil); got != "127.0.0.1" {
		t.Fatalf("without proxy trust, client IP = %q", got)
	}
	req.RemoteAddr = "192.0.2.30:8080"
	if got := ClientIP(req, loopback); got != "192.0.2.30" {
		t.Fatalf("nonlocal peer IP = %q", got)
	}
}

func TestClientIPFromTunnelPeer(t *testing.T) {
	tunnel, err := ParseProxies(false, "100.127.193.124, 10.0.0.0/8")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "100.127.193.124:51000"
	req.Header.Set("CF-Connecting-IP", "198.51.100.7")
	req.Header.Set("X-Forwarded-For", "203.0.113.9")
	if got := ClientIP(req, tunnel); got != "198.51.100.7" {
		t.Fatalf("CF-Connecting-IP not used: %q", got)
	}
	req.Header.Del("CF-Connecting-IP")
	req.Header.Set("X-Forwarded-For", "203.0.113.1, 203.0.113.9, 10.1.2.3")
	if got := ClientIP(req, tunnel); got != "203.0.113.9" {
		t.Fatalf("rightmost untrusted hop = %q", got)
	}
	req.RemoteAddr = "192.0.2.50:51000"
	req.Header.Set("CF-Connecting-IP", "198.51.100.7")
	if got := ClientIP(req, tunnel); got != "192.0.2.50" {
		t.Fatalf("untrusted peer spoofed IP: %q", got)
	}
	if _, err := ParseProxies(false, "not-an-ip"); err == nil {
		t.Fatal("bad proxy entry accepted")
	}
}

func TestFingerprint(t *testing.T) {
	req := func(remote, ua string) *http.Request {
		r := httptest.NewRequest(http.MethodGet, "/", nil)
		r.RemoteAddr = remote
		r.Header.Set("User-Agent", ua)
		r.Header.Set("Accept-Language", "id-ID")
		return r
	}
	a := Fingerprint(req("198.51.100.7:1", "Dart/3.9"), nil)
	if b := Fingerprint(req("198.51.100.200:2", "Dart/3.9"), nil); a != b {
		t.Fatal("same /24 and headers must share a fingerprint")
	}
	if b := Fingerprint(req("198.51.101.7:1", "Dart/3.9"), nil); a == b {
		t.Fatal("different /24 must change the fingerprint")
	}
	if b := Fingerprint(req("198.51.100.7:1", "curl/8"), nil); a == b {
		t.Fatal("different user agent must change the fingerprint")
	}
}

func TestDecodeUsesRequestBodyLimit(t *testing.T) {
	body := strings.NewReader(`{"value":"x"}` + strings.Repeat(" ", MaxBodyBytes))
	req := httptest.NewRequest(http.MethodPost, "/", body)
	req.Body = http.MaxBytesReader(httptest.NewRecorder(), req.Body, MaxBodyBytes)
	var dst struct {
		Value string `json:"value"`
	}
	if _, ok := Decode(req, &dst).(*http.MaxBytesError); !ok {
		t.Fatal("oversized request did not return a body limit error")
	}
}
