package geo

import (
	"math"
	"regexp"
	"strconv"
	"strings"
)

const earthRadiusM = 6371008.8

const WalkSpeedKmh = 4.5

func Haversine(lat1, lng1, lat2, lng2 float64) float64 {
	rad := math.Pi / 180
	dLat := (lat2 - lat1) * rad
	dLng := (lng2 - lng1) * rad
	a := math.Sin(dLat/2)*math.Sin(dLat/2) +
		math.Cos(lat1*rad)*math.Cos(lat2*rad)*math.Sin(dLng/2)*math.Sin(dLng/2)
	return 2 * earthRadiusM * math.Asin(math.Min(1, math.Sqrt(a)))
}

func LineLength(coords [][2]float64) float64 {
	total := 0.0
	for i := 1; i < len(coords); i++ {
		a, b := coords[i-1], coords[i]
		total += Haversine(a[1], a[0], b[1], b[0])
	}
	return total
}

func WalkMinutes(distanceM float64) int {
	if distanceM <= 0 {
		return 0
	}
	return int(math.Ceil(distanceM / (WalkSpeedKmh * 1000 / 60)))
}

var Indonesia = [4]float64{94.5, -11.5, 141.5, 6.5}

func InIndonesia(lat, lng float64) bool {
	return InBBox(Indonesia, lat, lng)
}

func InBBox(bbox [4]float64, lat, lng float64) bool {
	return lng >= bbox[0] && lat >= bbox[1] && lng <= bbox[2] && lat <= bbox[3]
}

var radiusRe = regexp.MustCompile(`(?i)(?:radius|sejauh|jarak)(?:\s+(?:maksimal|maksimum|terjauh))?\s+(\d+(?:[.,]\d+)?)\s*(km|kilometer|meter|m)\b`)

func MaxRadiusKm(text string) (km float64, ok bool) {
	for _, m := range radiusRe.FindAllStringSubmatch(text, -1) {
		v, err := strconv.ParseFloat(strings.ReplaceAll(m[1], ",", "."), 64)
		if err != nil {
			continue
		}
		if unit := strings.ToLower(m[2]); unit == "m" || unit == "meter" {
			v /= 1000
		}
		if !ok || v > km {
			km, ok = v, true
		}
	}
	return km, ok
}
