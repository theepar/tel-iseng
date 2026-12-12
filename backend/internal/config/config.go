package config

import (
	"bufio"
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"fmt"
	"net/url"
	"os"
	"regexp"
	"strings"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/httpx"
)

type Config struct {
	Addr    string
	DBPath  string
	DataDir string

	MagmaBaseURL        string
	MagmaAppID          string
	MagmaSecretKey      string
	MagmaPollEvery      time.Duration
	MagmaAllowedDevices map[string]struct{}
	FCMProjectID        string

	ValhallaURL string
	Ranker      bool

	SigningKey ed25519.PrivateKey

	TrustProxy httpx.Proxies
}

var deviceIDPattern = regexp.MustCompile(`^[a-z2-7]{16}$`)
var projectIDPattern = regexp.MustCompile(`^[a-z][a-z0-9-]{4,28}[a-z0-9]$`)

func (c Config) MagmaEnabled() bool {
	return c.MagmaBaseURL != ""
}

func Load(envFile string) (Config, error) {
	if err := loadDotEnv(envFile); err != nil {
		return Config{}, err
	}

	cfg := Config{
		Addr:                getenv("ADDR", ":8090"),
		DBPath:              getenv("DB_PATH", "var/app.db"),
		DataDir:             getenv("DATA_DIR", "data"),
		MagmaBaseURL:        strings.TrimRight(os.Getenv("MAGMA_BASE_URL"), "/"),
		MagmaAppID:          os.Getenv("MAGMA_APP_ID"),
		MagmaSecretKey:      os.Getenv("MAGMA_SECRET_KEY"),
		ValhallaURL:         strings.TrimRight(os.Getenv("VALHALLA_URL"), "/"),
		MagmaAllowedDevices: map[string]struct{}{},
		FCMProjectID:        strings.TrimSpace(os.Getenv("FCM_PROJECT_ID")),
		Ranker:              os.Getenv("RANKER") == "on",
	}

	if cfg.FCMProjectID != "" && !projectIDPattern.MatchString(cfg.FCMProjectID) {
		return Config{}, errors.New("FCM_PROJECT_ID must be a Google Cloud project ID")
	}
	if cfg.MagmaBaseURL != "" {
		upstream, err := url.Parse(cfg.MagmaBaseURL)
		if err != nil || upstream.Scheme != "https" || upstream.Hostname() == "" ||
			upstream.User != nil || upstream.ForceQuery || upstream.RawQuery != "" || upstream.Fragment != "" {
			return Config{}, errors.New("MAGMA_BASE_URL must be a valid HTTPS base URL")
		}
	}
	if cfg.ValhallaURL != "" {
		upstream, err := url.Parse(cfg.ValhallaURL)
		if err != nil || (upstream.Scheme != "http" && upstream.Scheme != "https") || upstream.Hostname() == "" ||
			upstream.User != nil || upstream.RawQuery != "" || upstream.Fragment != "" {
			return Config{}, errors.New("VALHALLA_URL must be a valid http or https base URL")
		}
	}
	for entry := range strings.SplitSeq(os.Getenv("MAGMA_ALLOWED_DEVICE_IDS"), ",") {
		id := strings.TrimSpace(entry)
		if id == "" {
			continue
		}
		if !deviceIDPattern.MatchString(id) {
			return Config{}, errors.New("MAGMA_ALLOWED_DEVICE_IDS must contain comma-separated device IDs")
		}
		cfg.MagmaAllowedDevices[id] = struct{}{}
	}

	proxies, err := httpx.ParseProxies(os.Getenv("TRUST_PROXY") == "true", os.Getenv("TRUSTED_PROXIES"))
	if err != nil {
		return Config{}, errors.New("TRUSTED_PROXIES must be comma-separated IP addresses or CIDR ranges")
	}
	cfg.TrustProxy = proxies

	poll, err := time.ParseDuration(getenv("MAGMA_POLL_EVERY", "3m"))
	if err != nil || poll < time.Minute {
		return Config{}, errors.New("MAGMA_POLL_EVERY must be a duration of at least 1m")
	}
	cfg.MagmaPollEvery = poll

	seed, err := decodeKey("SIGNING_KEY", ed25519.SeedSize)
	if err != nil {
		return Config{}, err
	}
	cfg.SigningKey = ed25519.NewKeyFromSeed(seed)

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
