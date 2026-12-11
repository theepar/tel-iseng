package magma

import (
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
)

var (
	keysCode        = []string{"code", "ga_code", "code_ga", "kode", "volcano_code"}
	keysName        = []string{"name", "nama", "ga_nama_gapi", "nama_gunung_api", "volcano_name", "gunung_api"}
	keysLevel       = []string{"level", "ga_status", "status_level", "activity_level", "cu_status", "status"}
	keysSince       = []string{"since", "status_date", "date", "tanggal", "updated_at"}
	keysLat         = []string{"latitude", "lat", "ga_lat_gapi"}
	keysLng         = []string{"longitude", "lng", "lon", "ga_lon_gapi"}
	keysID          = []string{"id", "uuid", "noticenumber", "notice_number"}
	keysDatetime    = []string{"iso_datetime", "local_datetime", "datetime", "date_time", "waktu", "date", "tanggal", "created_at"}
	keysRekomendasi = []string{"rekomendasi", "recommendation", "rekomendasi_text"}
	keysMagnitude   = []string{"magnitude", "magnitudo", "mag"}
	keysDepth       = []string{"kedalaman", "depth"}
	keysTsunami     = []string{"berpotensi_tsunami", "potensi_tsunami", "tsunami"}
	keysRegency     = []string{"kabupaten_kota", "kabupaten", "kota", "regency"}
	keysVarReport   = []string{"laporan_terakhir", "latest_report", "laporan"}
)

func unwrap(v any) any {
	for range 4 {
		m, ok := v.(map[string]any)
		if !ok {
			return v
		}
		d, ok := m["data"]
		if !ok {
			return v
		}
		v = d
	}
	return v
}

func asList(v any) []map[string]any {
	v = unwrap(v)
	arr, ok := v.([]any)
	if !ok {
		if m, ok := v.(map[string]any); ok {
			return []map[string]any{m}
		}
		return nil
	}
	out := make([]map[string]any, 0, len(arr))
	for _, it := range arr {
		if m, ok := it.(map[string]any); ok {
			out = append(out, m)
		}
	}
	return out
}

func first(v any) map[string]any {
	if l := asList(v); len(l) > 0 {
		return l[0]
	}
	return nil
}

func lookup(m map[string]any, keys []string) (any, bool) {
	for _, k := range keys {
		if v, ok := m[k]; ok && v != nil {
			return v, true
		}
	}
	return nil, false
}

func str(m map[string]any, keys []string) string {
	v, ok := lookup(m, keys)
	if !ok {
		return ""
	}
	switch x := v.(type) {
	case string:
		return strings.TrimSpace(x)
	case json.Number:
		return x.String()
	case float64:
		return strconv.FormatFloat(x, 'f', -1, 64)
	case bool:
		return strconv.FormatBool(x)
	}
	return ""
}

func num(m map[string]any, keys []string) *float64 {
	v, ok := lookup(m, keys)
	if !ok {
		return nil
	}
	var f float64
	var err error
	switch x := v.(type) {
	case json.Number:
		f, err = x.Float64()
	case float64:
		f = x
	case string:

		fields := strings.Fields(x)
		if len(fields) == 0 {
			return nil
		}
		f, err = strconv.ParseFloat(strings.ReplaceAll(fields[0], ",", "."), 64)
	default:
		return nil
	}
	if err != nil {
		return nil
	}
	return &f
}

func obj(m map[string]any, keys []string) map[string]any {
	v, _ := lookup(m, keys)
	o, _ := v.(map[string]any)
	return o
}

func findString(v any, keys ...string) string {
	switch x := v.(type) {
	case map[string]any:
		for _, k := range keys {
			if s, ok := x[k].(string); ok && s != "" {
				return s
			}
		}
		for _, child := range x {
			if s := findString(child, keys...); s != "" {
				return s
			}
		}
	case []any:
		for _, child := range x {
			if s := findString(child, keys...); s != "" {
				return s
			}
		}
	}
	return ""
}

func recommendations(m map[string]any) string {
	v, _ := lookup(m, keysRekomendasi)
	if items, ok := v.([]any); ok {
		var lines []string
		for _, item := range items {
			if line, ok := item.(string); ok && strings.TrimSpace(line) != "" {
				lines = append(lines, strings.TrimSpace(line))
			}
		}
		return strings.Join(lines, "\n")
	}
	return str(m, keysRekomendasi)
}

var (
	romanRe = regexp.MustCompile(`\b(IV|III|II|I)\b`)
	digitRe = regexp.MustCompile(`\b([1-4])\b`)
)

var LevelNames = map[int]string{1: "Normal", 2: "Waspada", 3: "Siaga", 4: "Awas"}

func parseLevel(v any) int {
	switch x := v.(type) {
	case json.Number:
		if n, err := x.Int64(); err == nil && n >= 1 && n <= 4 {
			return int(n)
		}
	case float64:
		if x >= 1 && x <= 4 {
			return int(x)
		}
	case string:
		up := strings.ToUpper(x)
		if m := romanRe.FindStringSubmatch(up); m != nil {
			return map[string]int{"I": 1, "II": 2, "III": 3, "IV": 4}[m[1]]
		}
		if m := digitRe.FindStringSubmatch(up); m != nil {
			n, _ := strconv.Atoi(m[1])
			return n
		}
		for lvl, name := range LevelNames {
			if strings.Contains(up, strings.ToUpper(name)) {
				return lvl
			}
		}
	}
	return 0
}

func parseBool(v any) bool {
	switch x := v.(type) {
	case bool:
		return x
	case json.Number:
		return x.String() != "0"
	case float64:
		return x != 0
	case string:
		s := strings.ToLower(strings.TrimSpace(x))
		if s == "" || s == "0" || s == "false" || strings.Contains(s, "tidak") {
			return false
		}
		return true
	}
	return false
}
