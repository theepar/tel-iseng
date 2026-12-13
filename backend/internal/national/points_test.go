package national

import (
	"path/filepath"
	"testing"
)

func TestShippedPointsCoverIndonesia(t *testing.T) {
	index, err := Load(filepath.Join("..", "..", "data", "national", "evac_points.json.gz"))
	if err != nil {
		t.Fatal(err)
	}
	if index.Len() < 40000 {
		t.Fatalf("only %d points", index.Len())
	}
	for name, at := range map[string][2]float64{
		"Banda Aceh": {5.5483, 95.3238}, "Jakarta": {-6.2, 106.8166}, "Palu": {-0.9, 119.87},
		"Ambon": {-3.695, 128.18}, "Jayapura": {-2.533, 140.717},
	} {
		near := index.Near(at[0], at[1], 20, 5)
		if len(near) == 0 {
			t.Errorf("no point near %s", name)
			continue
		}
		if near[0].Type != "assembly_point" || near[0].Name == "" || near[0].Description == "" || near[0].Source == "" {
			t.Errorf("%s: %+v", name, near[0])
		}
	}
	if got := index.Near(35.6, 139.7, 50, 5); len(got) != 0 {
		t.Errorf("outside Indonesia: %d", len(got))
	}
}

func TestMissingFileIsNotAnError(t *testing.T) {
	index, err := Load(filepath.Join(t.TempDir(), "none.gz"))
	if err != nil || index != nil || len(index.Near(-6.2, 106.8, 20, 5)) != 0 {
		t.Fatalf("%v %v", index, err)
	}
}
