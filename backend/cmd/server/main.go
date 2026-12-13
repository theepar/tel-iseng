package main

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/closures"
	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/config"
	"github.com/theepar/tel-iseng/backend/internal/fcm"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/national"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/routes"
	"github.com/theepar/tel-iseng/backend/internal/routing"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

var version = "dev"

func main() {
	log := slog.New(slog.NewTextHandler(os.Stderr, nil))
	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}

	var err error
	switch cmd {
	case "serve":
		err = serve(log)
	case "keygen":
		err = keygen()
	case "check-data":
		err = checkData()
	case "purge-magma":
		err = purgeMagma(log)
	case "magma-import-token":
		err = importMagmaToken(os.Stdin)
	case "healthcheck":
		err = healthcheck()
	default:
		err = fmt.Errorf("unknown command %q", cmd)
	}
	if err != nil {
		log.Error(cmd, "err", err)
		os.Exit(1)
	}
}

func serve(log *slog.Logger) error {
	cfg, err := config.Load(".env")
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	regions, err := region.Load(cfg.DataDir)
	if err != nil {
		return err
	}
	db, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return err
	}
	defer db.Close()

	alertStore := alerts.NewStore(db, cfg.SigningKey)
	cache := magma.NewCache(db)
	if cfg.FCMProjectID != "" {
		startAlertPush(ctx, log, cfg.FCMProjectID, regions, alertStore)
	}

	var agg *magma.Aggregator
	if cfg.MagmaEnabled() {
		client := magma.NewClient(cfg.MagmaBaseURL, cfg.MagmaAppID, cfg.MagmaSecretKey, cache)
		agg = &magma.Aggregator{
			API: client, Cache: cache, Log: log, Now: time.Now,
			RegionCodes: regions.VolcanoCodes(), PollEvery: cfg.MagmaPollEvery,
		}
		go agg.Poll(ctx, cfg.MagmaPollEvery, alertStore)
	} else {
		log.Warn("MAGMA base URL not set: /api/magma/* disabled")
	}

	go cleanupLoop(ctx, log, cache, alertStore)

	var advisor *routing.Advisor
	if cfg.ValhallaURL != "" {
		advisor = routing.NewAdvisor(community.NewStore(db, regions), closures.NewStore(db, regions), routing.NewClient(cfg.ValhallaURL))
		if cfg.Ranker {
			if ranker, err := routing.DefaultRanker(); err != nil {
				log.Warn("ranker disabled, using rules", "err", err)
			} else {
				advisor.Ranker = ranker
				log.Info("ranker enabled")
			}
		}
	} else {
		log.Warn("VALHALLA_URL not set: /api/regions/{slug}/route-advice disabled")
	}

	points, err := national.Load(filepath.Join(cfg.DataDir, "national", "evac_points.json.gz"))
	if err != nil {
		log.Warn("national evacuation points unavailable", "err", err)
	}

	handler := routes.New(routes.Deps{
		DB:                  db,
		Log:                 log,
		Regions:             regions,
		Auth:                auth.New(db),
		Magma:               agg,
		Alerts:              alertStore,
		Route:               advisor,
		Points:              points,
		MagmaAllowedDevices: cfg.MagmaAllowedDevices,
		TrustProxy:          cfg.TrustProxy,
		Version:             version,
	})

	srv := &http.Server{
		Addr:              cfg.Addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       20 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	errc := make(chan error, 1)
	go func() {
		log.Info("listening", "addr", cfg.Addr, "regions", len(regions.Regions()), "version", version)
		errc <- srv.ListenAndServe()
	}()

	select {
	case err := <-errc:
		if !errors.Is(err, http.ErrServerClosed) {
			return err
		}
	case <-ctx.Done():
	}
	shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	return srv.Shutdown(shutdownCtx)
}

func startAlertPush(ctx context.Context, log *slog.Logger, project string, regions *region.Store, alertStore *alerts.Store) {
	client, err := fcm.New(ctx, project)
	if err != nil {
		log.Warn("alert push disabled", "err", err)
		return
	}
	var topics []string
	for _, region := range regions.Regions() {
		topics = append(topics, "region-"+region.Slug)
	}
	if len(topics) == 0 {
		return
	}
	push, err := alertStore.NewPush(ctx, project, topics, client.Wake)
	if err != nil {
		log.Warn("alert push disabled", "err", err)
		return
	}
	log.Info("alert push enabled", "project", project, "topics", len(topics))
	go push.Run(ctx, log)
}

func cleanupLoop(ctx context.Context, log *slog.Logger, cache *magma.Cache, as *alerts.Store) {
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		if n, err := cache.PurgeExpired(ctx); err != nil {
			log.Warn("purge magma cache", "err", err)
		} else if n > 0 {
			log.Info("purged magma cache", "rows", n)
		}
		if _, err := as.PurgeExpired(ctx); err != nil {
			log.Warn("purge alerts", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func keygen() error {
	seed := make([]byte, ed25519.SeedSize)
	rand.Read(seed)
	pub := ed25519.NewKeyFromSeed(seed).Public().(ed25519.PublicKey)

	fmt.Printf("SIGNING_KEY=%s\n", base64.StdEncoding.EncodeToString(seed))
	fmt.Printf("# Bundle this public key in the app to verify alerts:\n")
	fmt.Printf("# ALERT_PUBLIC_KEY=%s\n", base64.StdEncoding.EncodeToString(pub))
	return nil
}

func checkData() error {
	dir := os.Getenv("DATA_DIR")
	if dir == "" {
		dir = "data"
	}
	s, err := region.Load(dir)
	if err != nil {
		return err
	}
	for _, r := range s.Regions() {
		p := s.Get(r.Slug)
		fmt.Printf("%s  version=%s shelters=%d routes=%d contacts=%d tiles=%.1fMB\n",
			r.Slug, r.DataVersion, len(p.Shelters), len(p.Routes), len(p.Contacts), r.TilesSizeMB)
	}
	return nil
}

func purgeMagma(log *slog.Logger) error {
	cfg, err := config.Load(".env")
	if err != nil {
		return err
	}
	ctx := context.Background()
	db, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return err
	}
	defer db.Close()

	n1, err := magma.NewCache(db).PurgeData(ctx)
	if err != nil {
		return err
	}
	n2, err := alerts.NewStore(db, cfg.SigningKey).PurgeAll(ctx)
	if err != nil {
		return err
	}
	log.Info("purged MAGMA data", "cache_rows", n1, "alerts", n2)
	return nil
}

func importMagmaToken(input io.Reader) error {
	const maxTokenSize = 8192
	token, err := io.ReadAll(io.LimitReader(input, maxTokenSize+1))
	if err != nil {
		return err
	}
	if len(token) > maxTokenSize {
		return errors.New("MAGMA bearer token exceeds maximum length")
	}
	cfg, err := config.Load(".env")
	if err != nil {
		return err
	}
	if !cfg.MagmaEnabled() {
		return errors.New("set MAGMA_BASE_URL before importing a token")
	}
	ctx := context.Background()
	db, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return err
	}
	defer db.Close()
	return magma.NewCache(db).ImportToken(ctx, string(token))
}

func healthcheck() error {
	addr := os.Getenv("ADDR")
	if addr == "" {
		addr = ":8090"
	}
	_, port, err := net.SplitHostPort(addr)
	if err != nil {
		return fmt.Errorf("bad ADDR %q: %w", addr, err)
	}
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/healthz")
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("healthz: HTTP %d", resp.StatusCode)
	}
	return nil
}
