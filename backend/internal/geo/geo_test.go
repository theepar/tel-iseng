package geo

import (
	"math"
	"testing"
)

func TestHaversineOneDegreeLatitude(t *testing.T) {
	got := Haversine(0, 0, 1, 0)
	if math.Abs(got-111195) > 50 {
		t.Fatalf("1 degree latitude = %.0f m, want ~111195", got)
	}
}

func TestHaversineSamePoint(t *testing.T) {
	if got := Haversine(-7.54, 110.44, -7.54, 110.44); got != 0 {
		t.Fatalf("same point = %v, want 0", got)
	}
}

func TestLineLength(t *testing.T) {
	line := [][2]float64{{110.0, -7.0}, {110.0, -7.01}, {110.0, -7.02}}
	got := LineLength(line)
	want := Haversine(-7.0, 110.0, -7.02, 110.0)
	if math.Abs(got-want) > 0.5 {
		t.Fatalf("LineLength = %.1f, want %.1f", got, want)
	}
	if LineLength(line[:1]) != 0 {
		t.Fatal("single point line must be 0")
	}
}

func TestWalkMinutes(t *testing.T) {
	cases := map[float64]int{0: 0, 75: 1, 4500: 60, 4501: 61}
	for dist, want := range cases {
		if got := WalkMinutes(dist); got != want {
			t.Errorf("WalkMinutes(%v) = %d, want %d", dist, got, want)
		}
	}
}

func TestInBBox(t *testing.T) {
	bbox := [4]float64{110.0, -7.9, 110.6, -7.3}
	if !InBBox(bbox, -7.54, 110.44) {
		t.Error("Merapi area should be inside")
	}
	if InBBox(bbox, -6.2, 106.8) {
		t.Error("Jakarta should be outside")
	}
}

func TestMaxRadiusKm(t *testing.T) {
	cases := []struct {
		text string
		want float64
		ok   bool
	}{
		{"Masyarakat agar tidak beraktivitas dalam radius 3 km dari puncak.", 3, true},
		{"dalam radius 2,5 km dan sektor tenggara radius 7 km", 7, true},
		{"RADIUS 4.5 KM dari kawah", 4.5, true},
		{"dalam radius 5 kilometer", 5, true},
		{"radius 10km dari pusat erupsi", 10, true},
		{"Tidak ada rekomendasi jarak.", 0, false},
		{"", 0, false},
	}
	for _, c := range cases {
		got, ok := MaxRadiusKm(c.text)
		if ok != c.ok || got != c.want {
			t.Errorf("MaxRadiusKm(%q) = %v,%v want %v,%v", c.text, got, ok, c.want, c.ok)
		}
	}
}
