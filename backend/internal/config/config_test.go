package config

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func setEnv(t *testing.T) {
	t.Setenv("DATA_KEY", base64.StdEncoding.EncodeToString(make([]byte, 32)))
	t.Setenv("SIGNING_KEY", base64.StdEncoding.EncodeToString(make([]byte, 32)))
}

func TestLoadDefaults(t *testing.T) {
	setEnv(t)
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Addr != ":8090" || cfg.MagmaEnabled() || cfg.MagmaPollEvery.Minutes() != 3 {
		t.Fatalf("cfg = %+v", cfg)
	}
}

func TestLoadRequiresKeys(t *testing.T) {
	t.Setenv("DATA_KEY", "")
	t.Setenv("SIGNING_KEY", "")
	if _, err := Load(""); err == nil || !strings.Contains(err.Error(), "DATA_KEY") {
		t.Fatalf("want DATA_KEY error, got %v", err)
	}
}

func TestDotEnvDoesNotOverride(t *testing.T) {
	setEnv(t)
	t.Setenv("ADDR", ":9999")
	t.Setenv("MAGMA_APP_ID", "")
	os.Unsetenv("MAGMA_APP_ID")
	path := filepath.Join(t.TempDir(), ".env")
	os.WriteFile(path, []byte("# comment\nADDR=:1111\nMAGMA_APP_ID=\"from-file\"\n"), 0o600)

	cfg, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Addr != ":9999" {
		t.Fatal("environment must win over .env")
	}
	if cfg.MagmaAppID != "from-file" {
		t.Fatalf("MAGMA_APP_ID = %q", cfg.MagmaAppID)
	}
	os.Unsetenv("MAGMA_APP_ID")
}

func TestVolunteerPins(t *testing.T) {
	setEnv(t)
	t.Setenv("VOLUNTEER_PINS", "magelang-sleman=pbkdf2$1$abc$def, other=pbkdf2$1$x$y")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.VolunteerPins["magelang-sleman"] != "pbkdf2$1$abc$def" || len(cfg.VolunteerPins) != 2 {
		t.Fatalf("pins = %v", cfg.VolunteerPins)
	}
	t.Setenv("VOLUNTEER_PINS", "broken")
	if _, err := Load(""); err == nil {
		t.Fatal("bad entry must fail")
	}
}

func TestMagmaConfiguration(t *testing.T) {
	setEnv(t)
	t.Setenv("MAGMA_BASE_URL", "https://magma.example.test/data/")
	t.Setenv("MAGMA_ALLOWED_DEVICE_IDS", "abcdefghijklmnop, bcdefghijklmnopq")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.MagmaBaseURL != "https://magma.example.test/data" || len(cfg.MagmaAllowedDevices) != 2 {
		t.Fatal("unexpected MAGMA configuration")
	}

	t.Setenv("MAGMA_BASE_URL", "http://magma.example.test/data")
	if _, err := Load(""); err == nil {
		t.Fatal("MAGMA upstream must require HTTPS")
	}
}
