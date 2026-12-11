// Package config loads server settings from environment variables and an
// optional .env file. Secrets (MAGMA credentials, keys, PIN hashes) live only
// here and are never logged.
package config

import (
	"bufio"
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"
)

type Config struct {
	Addr    string
	DBPath  string
	DataDir string

	MagmaBaseURL   string
	MagmaAppID     string
	MagmaSecretKey string
	MagmaPollEvery time.Duration

	// DataKey encrypts group secrets at rest (AES-256-GCM).
	DataKey []byte
	// SigningKey signs ALERT payloads so phones can verify them offline.
	SigningKey ed25519.PrivateKey

	// VolunteerPins maps region slug to a PIN hash (see auth.HashPIN).
	VolunteerPins map[string]string

	// TrustProxy makes the server read the client IP from X-Forwarded-For.
	TrustProxy bool
}

// MagmaEnabled reports whether MAGMA credentials are configured.
func (c Config) MagmaEnabled() bool {
	return c.MagmaBaseURL != "" && c.MagmaAppID != "" && c.MagmaSecretKey != ""
}

// Load reads the environment. Values already set in the environment win over
// values from the .env file at envFile (ignored when missing).
func Load(envFile string) (Config, error) {
	if err := loadDotEnv(envFile); err != nil {
		return Config{}, err
	}

	cfg := Config{
		Addr:           getenv("ADDR", ":8090"),
		DBPath:         getenv("DB_PATH", "var/app.db"),
		DataDir:        getenv("DATA_DIR", "data"),
		MagmaBaseURL:   strings.TrimRight(os.Getenv("MAGMA_BASE_URL"), "/"),
		MagmaAppID:     os.Getenv("MAGMA_APP_ID"),
		MagmaSecretKey: os.Getenv("MAGMA_SECRET_KEY"),
		TrustProxy:     os.Getenv("TRUST_PROXY") == "true",
		VolunteerPins:  map[string]string{},
	}

	poll, err := time.ParseDuration(getenv("MAGMA_POLL_EVERY", "3m"))
	if err != nil || poll < time.Minute {
		return Config{}, errors.New("MAGMA_POLL_EVERY must be a duration of at least 1m")
	}
	cfg.MagmaPollEvery = poll

	dataKey, err := decodeKey("DATA_KEY", 32)
	if err != nil {
		return Config{}, err
	}
	cfg.DataKey = dataKey

	seed, err := decodeKey("SIGNING_KEY", ed25519.SeedSize)
	if err != nil {
		return Config{}, err
	}
	cfg.SigningKey = ed25519.NewKeyFromSeed(seed)

	for entry := range strings.SplitSeq(os.Getenv("VOLUNTEER_PINS"), ",") {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		slug, hash, ok := strings.Cut(entry, "=")
		if !ok || slug == "" || hash == "" {
			return Config{}, fmt.Errorf("VOLUNTEER_PINS: bad entry %q, want slug=hash", slug)
		}
		cfg.VolunteerPins[slug] = hash
	}

	return cfg, nil
}

func decodeKey(name string, size int) ([]byte, error) {
	raw := os.Getenv(name)
	if raw == "" {
		return nil, fmt.Errorf("%s is required (run `server keygen`)", name)
	}
	key, err := base64.StdEncoding.DecodeString(raw)
	if err != nil || len(key) != size {
		return nil, fmt.Errorf("%s must be %d bytes, base64 encoded", name, size)
	}
	return key, nil
}

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

// loadDotEnv sets KEY=VALUE pairs from path without overriding existing
// variables. Lines starting with # are comments. Quotes around values are
// stripped.
func loadDotEnv(path string) error {
	if path == "" {
		return nil
	}
	f, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, val, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		key = strings.TrimSpace(key)
		val = strings.Trim(strings.TrimSpace(val), `"'`)
		if _, exists := os.LookupEnv(key); !exists {
			os.Setenv(key, val)
		}
	}
	return sc.Err()
}
