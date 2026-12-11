package httpx

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAcceptsGzip(t *testing.T) {
	cases := map[string]bool{
		"":                  false,
		"gzip":              true,
		"deflate, gzip;q=1": true,
		"GZIP":              true,
		"*":                 true,
		"gzip;q=0":          false,
		"gzip; q=0.0":       false,
		"br, deflate":       false,
		"identity":          false,
	}
	for header, want := range cases {
		if got := acceptsGzip(header); got != want {
			t.Errorf("acceptsGzip(%q) = %v, want %v", header, got, want)
		}
	}
}

func TestGzipSkipsNonText(t *testing.T) {
	h := Gzip(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/png")
		w.Write([]byte(strings.Repeat("x", 4*GzipMinBytes)))
	}))
	req := httptest.NewRequest("GET", "/img", nil)
	req.Header.Set("Accept-Encoding", "gzip")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Header().Get("Content-Encoding") != "" || rec.Body.Len() != 4*GzipMinBytes {
		t.Fatalf("binary body must pass through: %v len=%d", rec.Header(), rec.Body.Len())
	}
}

func TestGzipKeepsStatusForSmallBody(t *testing.T) {
	h := Gzip(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		Error(w, http.StatusNotFound, "not_found", "")
	}))
	req := httptest.NewRequest("GET", "/x", nil)
	req.Header.Set("Accept-Encoding", "gzip")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusNotFound || rec.Header().Get("Content-Encoding") != "" ||
		!strings.Contains(rec.Body.String(), "not_found") {
		t.Fatalf("small error body: %d %v %q", rec.Code, rec.Header(), rec.Body.String())
	}
}
