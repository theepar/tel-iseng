package community

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"slices"

	"github.com/theepar/tel-iseng/backend/internal/region"
)

func (s *Store) Pack(ctx context.Context, slug, since string) (*region.Pack, error) {
	base := s.regions.Get(slug)
	if base == nil {
		return nil, ErrNotFound
	}
	published, err := s.published(ctx, slug)
	if err != nil {
		return nil, err
	}
	if len(published) == 0 {
		return s.regions.Since(slug, since), nil
	}

	h := sha256.New()
	h.Write([]byte(base.DataVersion))
	if err := json.NewEncoder(h).Encode(published); err != nil {
		return nil, err
	}
	version := hex.EncodeToString(h.Sum(nil))[:12]
	if version == since {
		return &region.Pack{DataVersion: version}, nil
	}

	pack := *base
	meta := *base.Region
	meta.DataVersion = version
	pack.Region = &meta
	pack.DataVersion = version
	pack.Shelters = slices.Clone(base.Shelters)
	for _, site := range published {
		pack.Shelters = append(pack.Shelters, region.Shelter{
			ID: site.ID, Name: site.Name, Type: site.Kind, Lat: site.Lat, Lng: site.Lng,
			Address: site.Address, Capacity: site.Capacity, Active: true, Source: "community",
			Description: site.Description, Needs: site.Needs, UpdatedAt: site.UpdatedAt,
		})
	}
	return &pack, nil
}
