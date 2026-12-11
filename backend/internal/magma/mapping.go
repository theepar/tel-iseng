package magma

// Field mapping for MAGMA JSON responses.
//
// VERIFY AGAINST MAGMA_API_reference.md: the exact response field names were
// not available when this was written. Each lookup tries several candidate
// keys, so fixing a mismatch means adding the real key name to the lists
// below. Everything else in the package goes through these helpers.

import (
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var (
	keysCode        = []string{"code", "ga_code", "kode", "volcano_code"}
	keysName        = []string{"name", "nama", "ga_nama_gapi", "volcano_name", "gunung_api"}
	keysLevel       = []string{"level", "status_level", "activity_level", "cu_status", "status"}
	keysSince       = []string{"since", "status_date", "date", "tanggal", "updated_at"}
	keysLat         = []string{"latitude", "lat", "ga_lat_gapi"}
	keysLng         = []string{"longitude", "lng", "lon", "ga_lon_gapi"}
	keysID          = []string{"id", "uuid", "noticenumber", "notice_number"}
	keysDatetime    = []string{"datetime", "date_time", "waktu", "date", "tanggal", "created_at"}
	keysRekomendasi = []string{"rekomendasi", "recommendation", "rekomendasi_text"}
	keysMagnitude   = []string{"magnitude", "magnitudo", "mag"}
	keysDepth       = []string{"kedalaman", "depth"}
	keysTsunami     = []string{"berpotensi_tsunami", "potensi_tsunami", "tsunami"}
	keysRegency     = []string{"kabupaten_kota", "kabupaten", "kota", "regency"}
	keysVarReport   = []string{"laporan_terakhir", "latest_report", "laporan"}
)

// unwrap follows {"data": ...} envelopes (including paginated ones).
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

// asList returns the objects of a list response.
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

// first returns the first object of a "latest" response.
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
		// "5.2 SR" or "-7,54" → first token, comma as decimal point.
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

// findString searches a JSON document (depth-first) for the first string
// value under any of keys. Used for the login response.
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

var jakarta = time.FixedZone("WIB", 7*3600)

// parseTime accepts RFC 3339 or "YYYY-MM-DD HH:MM:SS" (assumed WIB).
func parseTime(s string) (time.Time, bool) {
	if s == "" {
		return time.Time{}, false
	}
	if t, err := time.Parse(time.RFC3339, s); err == nil {
		return t, true
	}
	for _, layout := range []string{"2006-01-02 15:04:05", "2006-01-02T15:04:05", "2006-01-02"} {
		if t, err := time.ParseInLocation(layout, s, jakarta); err == nil {
			return t, true
		}
	}
	return time.Time{}, false
}

var (
	romanRe = regexp.MustCompile(`\b(IV|III|II|I)\b`)
	digitRe = regexp.MustCompile(`\b([1-4])\b`)
)

// LevelNames maps activity level to its official Indonesian status.
var LevelNames = map[int]string{1: "Normal", 2: "Waspada", 3: "Siaga", 4: "Awas"}

// parseLevel reads a volcano activity level from a number or text such as
// "Level III (Siaga)", "Siaga" or "3". Returns 0 when unknown.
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

// parseBool reads true/false, 1/0, or Indonesian text ("Tidak berpotensi
// tsunami" is false; "Berpotensi tsunami" is true).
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
