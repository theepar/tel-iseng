package routing

import (
	"fmt"
	"strings"
)

type Step struct {
	Kind        string `json:"kind"`
	Instruction string `json:"instruction"`
	Street      string `json:"street,omitempty"`
	DistanceM   int    `json:"distance_m"`
	DurationS   int    `json:"duration_s"`
	Index       int    `json:"index"`
}

type maneuver struct {
	Type       int      `json:"type"`
	Streets    []string `json:"street_names"`
	Length     float64  `json:"length"`
	Time       float64  `json:"time"`
	Begin      int      `json:"begin_shape_index"`
	Roundabout int      `json:"roundabout_exit_count"`
}

var maneuvers = map[int][2]string{
	1:  {"depart", "Mulai perjalanan"},
	2:  {"depart", "Mulai perjalanan"},
	3:  {"depart", "Mulai perjalanan"},
	4:  {"arrive", "Tiba di tujuan"},
	5:  {"arrive", "Tujuan ada di sebelah kanan"},
	6:  {"arrive", "Tujuan ada di sebelah kiri"},
	9:  {"slight_right", "Serong kanan"},
	10: {"right", "Belok kanan"},
	11: {"sharp_right", "Belok tajam ke kanan"},
	12: {"uturn", "Putar balik"},
	13: {"uturn", "Putar balik"},
	14: {"sharp_left", "Belok tajam ke kiri"},
	15: {"left", "Belok kiri"},
	16: {"slight_left", "Serong kiri"},
	18: {"slight_right", "Ambil jalan akses kanan"},
	19: {"slight_left", "Ambil jalan akses kiri"},
	20: {"slight_right", "Keluar ke kanan"},
	21: {"slight_left", "Keluar ke kiri"},
	23: {"slight_right", "Ambil lajur kanan"},
	24: {"slight_left", "Ambil lajur kiri"},
	25: {"merge", "Bergabung ke jalan"},
	26: {"roundabout", "Masuk bundaran"},
	27: {"roundabout", "Keluar dari bundaran"},
	28: {"ferry", "Naik feri"},
	29: {"ferry", "Turun dari feri"},
	37: {"merge", "Bergabung ke kanan"},
	38: {"merge", "Bergabung ke kiri"},
}

func steps(in []maneuver) []Step {
	out := make([]Step, 0, len(in))
	for _, m := range in {
		kind, text := "straight", "Lurus terus"
		if known, ok := maneuvers[m.Type]; ok {
			kind, text = known[0], known[1]
		}
		if m.Type == 26 && m.Roundabout > 0 {
			text = fmt.Sprintf("%s, ambil jalan keluar ke-%d", text, m.Roundabout)
		}
		out = append(out, Step{
			Kind: kind, Instruction: text, Street: strings.Join(m.Streets, " / "),
			DistanceM: int(m.Length*1000 + 0.5), DurationS: int(m.Time + 0.5), Index: m.Begin,
		})
	}
	return out
}
