package routes

import (
	"net/http"
	"testing"
)

func TestBrowsersCanCallTheAPICrossOrigin(t *testing.T) {
	ts := newTestServer(t, false)
	req, _ := http.NewRequest(http.MethodOptions, ts.URL+"/api/forums/magelang-sleman:shl-posko-1/messages", nil)
	req.Header.Set("Origin", "http://localhost:5000")
	req.Header.Set("Access-Control-Request-Method", "POST")
	req.Header.Set("Access-Control-Request-Headers", "x-device-id,x-signature,x-timestamp,content-type")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent || resp.Header.Get("Access-Control-Allow-Origin") != "*" ||
		resp.Header.Get("Access-Control-Allow-Headers") == "" {
		t.Fatalf("preflight: %d %v", resp.StatusCode, resp.Header)
	}

	get, err := http.Get(ts.URL + "/api/regions")
	if err != nil {
		t.Fatal(err)
	}
	get.Body.Close()
	if get.StatusCode != http.StatusOK || get.Header.Get("Access-Control-Allow-Origin") != "*" {
		t.Fatalf("simple request: %d %v", get.StatusCode, get.Header)
	}
}
