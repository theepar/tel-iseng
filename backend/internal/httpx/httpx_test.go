package httpx

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestClientIPFromTrustedProxy(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "127.0.0.1:8080"
	req.Header.Set("X-Forwarded-For", "2001:db8::5")
	if got := ClientIP(req, true); got != "2001:db8::5" {
		t.Fatalf("client IP = %q", got)
	}
	if got := ClientIP(req, false); got != "127.0.0.1" {
		t.Fatalf("without proxy trust, client IP = %q", got)
	}
	req.RemoteAddr = "192.0.2.30:8080"
	if got := ClientIP(req, true); got != "192.0.2.30" {
		t.Fatalf("nonlocal peer IP = %q", got)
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
