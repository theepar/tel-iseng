package fcm

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNewFailsClearlyWithoutCredentials(t *testing.T) {
	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", filepath.Join(t.TempDir(), "missing.json"))
	t.Setenv("HOME", t.TempDir())
	t.Setenv("APPDATA", t.TempDir())
	client, err := New(t.Context(), "tel-iseng")
	if err == nil || client != nil {
		t.Fatalf("expected an error, got %v %v", client, err)
	}
	if !strings.Contains(err.Error(), "application default credentials") {
		t.Fatalf("unhelpful error: %v", err)
	}
}

func TestNewBuildsTheProjectEndpoint(t *testing.T) {
	path := filepath.Join(t.TempDir(), "adc.json")
	body := `{"type":"authorized_user","client_id":"id","client_secret":"secret","refresh_token":"token"}`
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("GOOGLE_APPLICATION_CREDENTIALS", path)
	client, err := New(t.Context(), "tel-iseng")
	if err != nil {
		t.Fatal(err)
	}
	want := "https://fcm.googleapis.com/v1/projects/tel-iseng/messages:send"
	if client.endpoint != want {
		t.Fatalf("endpoint %q", client.endpoint)
	}
}
