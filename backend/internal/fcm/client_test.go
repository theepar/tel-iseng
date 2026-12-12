package fcm

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestWakeSendsDataOnlyRequest(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Message      message          `json:"message"`
			Notification *json.RawMessage `json:"notification"`
		}
		decoder := json.NewDecoder(r.Body)
		decoder.DisallowUnknownFields()
		if err := decoder.Decode(&body); err != nil {
			t.Error(err)
		}
		if r.Method != http.MethodPost || r.Header.Get("Content-Type") != "application/json" {
			t.Errorf("unexpected request: %s %s", r.Method, r.Header.Get("Content-Type"))
		}
		if body.Message.Topic != "region-magelang-sleman" ||
			len(body.Message.Data) != 1 || body.Message.Data["type"] != "alert" ||
			body.Message.Android != (androidConfig{"HIGH", "120s", "alert-sync"}) ||
			body.Notification != nil {
			t.Errorf("unexpected wake body: %+v", body)
		}
		w.Header().Set("Retry-After", "125")
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	defer server.Close()

	client := &Client{http: server.Client(), endpoint: server.URL}
	retry, err := client.Wake(t.Context(), "region-magelang-sleman", 2*time.Minute)
	if err == nil || retry != 125*time.Second {
		t.Fatalf("expected retry information, got %v and %v", retry, err)
	}
}
