package geo

import "testing"

func TestMaxRadiusKmReadsSectorDistances(t *testing.T) {
	cases := map[string]float64{
		"Sungai Boyong sejauh maksimal 5 km, Bebeng sejauh maksimal 7 km. Lontaran dapat menjangkau radius 3 km dari puncak.": 7,
		"tidak beraktivitas dalam radius 5 km dan sektor tenggara sejauh 13 km":                                             13,
		"di luar jarak 500 meter dari tepi sungai, radius 2,5 km":                                                          2.5,
	}
	for text, want := range cases {
		if got, ok := MaxRadiusKm(text); !ok || got != want {
			t.Errorf("%q: got %v %v, want %v", text, got, ok, want)
		}
	}
	if _, ok := MaxRadiusKm("Gunung berada 10 km dari kota"); ok {
		t.Error("a plain distance is not a danger radius")
	}
}
