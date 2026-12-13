package region

import (
	"os"
	"path/filepath"
	"testing"
)

func TestBasemapDetectedWithoutRestart(t *testing.T) {
	dir := copySeed(t)
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s.Basemap() != nil || s.HasTiles(BasemapSlug) {
		t.Fatal("no basemap file: nothing to offer")
	}

	os.MkdirAll(filepath.Join(dir, "tiles"), 0o755)
	os.WriteFile(filepath.Join(dir, "tiles", BasemapSlug+".mbtiles"), make([]byte, 12<<20), 0o644)

	b := s.Basemap()
	if b == nil || b.TilesURL != "/tiles/indonesia.mbtiles" || b.TilesSizeMB != 12 || b.TilesSizeBytes != 12<<20 {
		t.Fatalf("basemap = %+v", b)
	}
	if !s.HasTiles(BasemapSlug) {
		t.Fatal("HasTiles must be true once the file exists")
	}
	if len(s.Regions()) != 1 {
		t.Fatalf("the basemap is not a region: %d regions", len(s.Regions()))
	}
}

func TestEmptyBasemapFileIgnored(t *testing.T) {
	dir := copySeed(t)
	os.MkdirAll(filepath.Join(dir, "tiles"), 0o755)
	os.WriteFile(filepath.Join(dir, "tiles", BasemapSlug+".mbtiles"), nil, 0o644)
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s.Basemap() != nil {
		t.Fatal("an empty file is not a basemap")
	}
}

func TestBasemapSlugReserved(t *testing.T) {
	dir := copySeed(t)
	if err := os.Rename(
		filepath.Join(dir, "regions", "magelang-sleman"),
		filepath.Join(dir, "regions", BasemapSlug),
	); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(dir); err == nil {
		t.Fatal("a region may not use the basemap slug")
	}
}
