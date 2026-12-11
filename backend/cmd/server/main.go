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
	"syscall"
	"time"

	"github.com/theepar/tel-iseng/backend/internal/alerts"
	"github.com/theepar/tel-iseng/backend/internal/auth"
	"github.com/theepar/tel-iseng/backend/internal/chat"
	"github.com/theepar/tel-iseng/backend/internal/config"
	"github.com/theepar/tel-iseng/backend/internal/groups"
	"github.com/theepar/tel-iseng/backend/internal/magma"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/routes"
	"github.com/theepar/tel-iseng/backend/internal/seal"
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
	case "shelters":
		err = shelterCommand(os.Args[2:])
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

	sealer, err := seal.New(cfg.DataKey)
	if err != nil {
		return err
	}
	groupSvc := groups.NewService(db, sealer)
	chatSvc := chat.NewService(db)
	alertStore := alerts.NewStore(db, cfg.SigningKey)
	cache := magma.NewCache(db)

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

	go cleanupLoop(ctx, log, cache, alertStore, groupSvc, chatSvc)

	handler := routes.New(routes.Deps{
		DB:                  db,
		Log:                 log,
		Regions:             regions,
		Auth:                auth.New(db),
		Groups:              groupSvc,
		Chat:                chatSvc,
		Magma:               agg,
		Alerts:              alertStore,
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

func cleanupLoop(ctx context.Context, log *slog.Logger, cache *magma.Cache, as *alerts.Store, gs *groups.Service, cs *chat.Service) {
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
		if err := gs.Cleanup(ctx); err != nil {
			log.Warn("groups cleanup", "err", err)
		}
		if err := cs.Cleanup(ctx); err != nil {
			log.Warn("chat cleanup", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

func keygen() error {
	dataKey := make([]byte, 32)
	rand.Read(dataKey)
	seed := make([]byte, ed25519.SeedSize)
	rand.Read(seed)
	pub := ed25519.NewKeyFromSeed(seed).Public().(ed25519.PublicKey)

	fmt.Printf("DATA_KEY=%s\n", base64.StdEncoding.EncodeToString(dataKey))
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

// healthcheck exits non-zero unless the local server answers /healthz. The
// distroless image has no shell or curl, so Docker's HEALTHCHECK calls this.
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
