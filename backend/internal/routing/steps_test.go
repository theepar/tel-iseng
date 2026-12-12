package routing

import "testing"

func TestStepsAreIndonesianAndKeepShapeIndex(t *testing.T) {
	got := steps([]maneuver{
		{Type: 1, Streets: []string{"Jalan Raya"}, Length: 0.2, Time: 150},
		{Type: 15, Begin: 4},
		{Type: 26, Roundabout: 2, Begin: 9},
		{Type: 99, Begin: 12},
	})
	want := []Step{
		{Kind: "depart", Instruction: "Mulai perjalanan", Street: "Jalan Raya", DistanceM: 200, DurationS: 150},
		{Kind: "left", Instruction: "Belok kiri", Index: 4},
		{Kind: "roundabout", Instruction: "Masuk bundaran, ambil jalan keluar ke-2", Index: 9},
		{Kind: "straight", Instruction: "Lurus terus", Index: 12},
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("step %d = %+v, want %+v", i, got[i], want[i])
		}
	}
}
