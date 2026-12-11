package main

import (
	"context"
	"encoding/json"
	"errors"
	"os"

	"github.com/theepar/tel-iseng/backend/internal/community"
	"github.com/theepar/tel-iseng/backend/internal/config"
	"github.com/theepar/tel-iseng/backend/internal/region"
	"github.com/theepar/tel-iseng/backend/internal/store"
)

func shelterCommand(args []string) error {
	pending := len(args) == 1 && args[0] == "pending"
	publish := len(args) == 2 && args[0] == "publish"
	if !pending && !publish {
		return errors.New("usage: server shelters pending | server shelters publish <id>")
	}

	cfg, err := config.Load(".env")
	if err != nil {
		return err
	}
	regions, err := region.Load(cfg.DataDir)
	if err != nil {
		return err
	}
	ctx := context.Background()
	db, err := store.Open(ctx, cfg.DBPath)
	if err != nil {
		return err
	}
	defer db.Close()

	shelters := community.NewStore(db, regions)
	var result any
	if pending {
		result, err = shelters.Pending(ctx)
	} else {
		result, err = shelters.Publish(ctx, args[1])
	}
	if err != nil {
		return err
	}
	output := json.NewEncoder(os.Stdout)
	output.SetIndent("", "  ")
	return output.Encode(result)
}
