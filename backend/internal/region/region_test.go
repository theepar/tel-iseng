package region

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const seedDir = "../testdata"

func TestLoadSeedData(t *testing.T) {
	s, err := Load(seedDir)
	if err != nil {
		t.Fatalf("seed data must load: %v", err)
	}
	p := s.Get("magelang-sleman")
	if p == nil {
		t.Fatal("magelang-sleman missing")
	}
	if len(p.Shelters) == 0 || len(p.Routes) == 0 || len(p.Contacts) == 0 {
		t.Fatal("seed region must have shelters, routes and contacts")
	}
	for _, r := range p.Routes {
		if r.DistanceM <= 0 || r.EstWalkMin <= 0 {
			t.Errorf("route %s: distance/walk not computed", r.ID)
		}
	}
	if len(p.DataVersion) != 12 {
		t.Errorf("data_version = %q, want 12 hex chars", p.DataVersion)
	}
	if got := s.VolcanoCodes(); len(got) != 1 || got[0] != "MER" {
		t.Errorf("VolcanoCodes = %v", got)
	}
}

func copySeed(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	src := filepath.Join(seedDir, "regions", "magelang-sleman")
	dst := filepath.Join(dir, "regions", "magelang-sleman")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range append(slices.Clone(packFiles), hazardFile) {
		b, err := os.ReadFile(filepath.Join(src, name))
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dst, name), b, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

func TestSinceAndVersionChange(t *testing.T) {
	dir := copySeed(t)
	s1, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	v1 := s1.Get("magelang-sleman").DataVersion

	if p := s1.Since("magelang-sleman", v1); p.Changed || p.Region != nil {
		t.Fatal("same version must return changed=false without data")
	}
	if p := s1.Since("magelang-sleman", "old"); !p.Changed || p.Region == nil {
		t.Fatal("old version must return the full pack")
	}
	if p := s1.Since("nope", ""); p != nil {
		t.Fatal("unknown region must be nil")
	}

	s2, _ := Load(dir)
	if v := s2.Get("magelang-sleman").DataVersion; v != v1 {
		t.Fatalf("version not stable: %s vs %s", v, v1)
	}

	path := filepath.Join(dir, "regions", "magelang-sleman", "contacts.json")
	b, _ := os.ReadFile(path)
	os.WriteFile(path, []byte(strings.Replace(string(b), "0800-0000-0003", "0800-0000-0009", 1)), 0o644)
	s3, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if v := s3.Get("magelang-sleman").DataVersion; v == v1 {
		t.Fatal("version must change after data edit")
	}
}

func TestTilesDetected(t *testing.T) {
	dir := copySeed(t)
	os.MkdirAll(filepath.Join(dir, "tiles"), 0o755)
	os.WriteFile(filepath.Join(dir, "tiles", "magelang-sleman.mbtiles"), make([]byte, 3<<20), 0o644)

	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	r := s.Get("magelang-sleman").Region
	if r.TilesURL != "/tiles/magelang-sleman.mbtiles" || r.TilesSizeMB != 3 || r.TilesSizeBytes != 3<<20 {
		t.Fatalf("tiles = %q %.1f MB", r.TilesURL, r.TilesSizeMB)
	}
	if !s.HasTiles("magelang-sleman") {
		t.Fatal("HasTiles must be true")
	}
}

func TestValidationRejectsBadData(t *testing.T) {
	cases := map[string]struct{ file, old, new string }{
		"bad shelter type":     {"shelters.json", `"type": "assembly_point"`, `"type": "hotel"`},
		"shelter outside bbox": {"shelters.json", `"lat": -7.6012`, `"lat": -6.2`},
		"unknown field":        {"contacts.json", `"sms_sos": true }`, `"sms_sos": true, "x": 1 }`},
		"route to missing":     {"routes.geojson", `"to_shelter": "shl-barak-1"`, `"to_shelter": "nope"`},
		"bad hazard":           {"routes.geojson", `"hazard_types": ["volcano"]`, `"hazard_types": ["fire"]`},
		"slug mismatch":        {"region.json", `"slug": "magelang-sleman"`, `"slug": "other"`},
		"bad zone kind":        {hazardFile, `"kind": "krb3"`, `"kind": "fire"`},
		"zone outside bbox":    {hazardFile, `[110.4800, -7.5100]`, `[111.4800, -7.5100]`},
	}
	for name, c := range cases {
		t.Run(name, func(t *testing.T) {
			dir := copySeed(t)
			path := filepath.Join(dir, "regions", "magelang-sleman", c.file)
			b, _ := os.ReadFile(path)
			if !strings.Contains(string(b), c.old) {
				t.Fatalf("fixture text %q not found", c.old)
			}
			os.WriteFile(path, []byte(strings.Replace(string(b), c.old, c.new, 1)), 0o644)
			if _, err := Load(dir); err == nil {
				t.Fatal("expected load error")
			}
		})
	}
}

func TestUnpublishedHidden(t *testing.T) {
	dir := copySeed(t)
	path := filepath.Join(dir, "regions", "magelang-sleman", "region.json")
	b, _ := os.ReadFile(path)
	os.WriteFile(path, []byte(strings.Replace(string(b), `"published": true`, `"published": false`, 1)), 0o644)
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s.Get("magelang-sleman") != nil || len(s.Regions()) != 0 {
		t.Fatal("unpublished region must be hidden")
	}
}

func TestHazardZonesOptional(t *testing.T) {
	dir := copySeed(t)
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	with := s.Get("magelang-sleman")
	if len(with.HazardZones) != 1 || with.HazardZones[0].Kind != "krb3" || len(with.HazardZones[0].Geometry) == 0 {
		t.Fatalf("seed hazard zones = %+v", with.HazardZones)
	}

	os.Remove(filepath.Join(dir, "regions", "magelang-sleman", hazardFile))
	s, err = Load(dir)
	if err != nil {
		t.Fatalf("region without hazard zones must load: %v", err)
	}
	without := s.Get("magelang-sleman")
	if without.HazardZones != nil || without.DataVersion == with.DataVersion {
		t.Fatalf("removing hazard zones must drop them and change the version: %+v", without.HazardZones)
	}
}

func TestHazardZoneRingMustClose(t *testing.T) {
	reg := &Region{BBox: [4]float64{110, -8, 111, -7}}
	zone := func(ring string) []byte {
		return []byte(`{"type":"FeatureCollection","features":[{"type":"Feature",
			"properties":{"id":"z","name":"Z","kind":"krb3","hazard_type":"volcano"},
			"geometry":{"type":"Polygon","coordinates":[` + ring + `]}}]}`)
	}
	if _, err := parseHazardZones(zone(`[[110.1,-7.1],[110.2,-7.1],[110.2,-7.2],[110.1,-7.1]]`), reg); err != nil {
		t.Fatalf("closed ring rejected: %v", err)
	}
	if _, err := parseHazardZones(zone(`[[110.1,-7.1],[110.2,-7.1],[110.2,-7.2],[110.15,-7.1]]`), reg); err == nil {
		t.Fatal("open ring must be rejected")
	}
}
