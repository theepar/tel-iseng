package routing

import (
	"fmt"
	"math"
	"slices"
	"strings"

	"github.com/theepar/tel-iseng/backend/internal/geo"
)

type Features struct {
	DurationMin     float64
	AvoidsHazards   bool
	Type            string
	HasHeight       bool
	HeightGainM     float64
	Capacity        int
	People          int
	NeedsMet        []string
	NeedsMissing    []string
	MissingCritical int
	MissingOther    int
	HasHeading      bool
	HeadingDiffDeg  float64

	FacilitiesUnknown bool
}

type Assessment struct {
	Score    float64
	Reasons  []string
	Warnings []string
}

func Evaluate(f Features) Assessment {
	s := f.DurationMin
	if !f.AvoidsHazards {
		s += hazardPenaltyMin
	}
	if f.Type == "assembly_point" {
		s += assemblyPenaltyMin
	}
	if f.HasHeight {
		s -= math.Max(-maxHeightMalusMin, math.Min(maxHeightBonusMin, f.HeightGainM/10))
	}

	var out Assessment
	if f.People > 0 {
		switch {
		case f.Capacity <= 0:
			out.Warnings = append(out.Warnings, "Kapasitas belum diketahui.")
		case f.Capacity >= f.People:
			out.Reasons = append(out.Reasons, fmt.Sprintf("Muat untuk %d orang.", f.People))
		default:
			s += CapacityShortfallMaxMin * (1 - float64(f.Capacity)/float64(f.People))
			out.Warnings = append(out.Warnings, fmt.Sprintf("Kapasitas %d orang mungkin tidak cukup untuk %d orang.", f.Capacity, f.People))
		}
	}
	if f.MissingCritical > 0 || f.MissingOther > 0 {
		s += float64(f.MissingCritical)*MissingCriticalPenaltyMin + float64(f.MissingOther)*MissingNeedPenaltyMin
	}
	if len(f.NeedsMet) > 0 {
		out.Reasons = append(out.Reasons, "Fasilitas sesuai kebutuhan: "+strings.Join(f.NeedsMet, ", ")+".")
	}
	if len(f.NeedsMissing) > 0 {
		out.Warnings = append(out.Warnings, "Tidak tersedia: "+strings.Join(f.NeedsMissing, ", ")+".")
	}
	if f.FacilitiesUnknown {
		out.Warnings = append(out.Warnings, "Fasilitas belum diketahui.")
	}
	if f.HasHeading {
		if p := HeadingMaxPenaltyMin * math.Min(1, math.Max(0, (f.HeadingDiffDeg-HeadingFreeDiffDeg)/HeadingRampDeg)); p > 0 {
			s += p
		}
		if f.HeadingDiffDeg > HeadingBehindDiffDeg {
			out.Warnings = append(out.Warnings, "Tujuan ada di belakang arah jalanmu.")
		}
	}
	out.Score = s
	return out
}

func buildFeatures(c *candidate, origin Point, originHeight *float64, in Input) Features {
	f := Features{
		DurationMin:   c.cell.DurationS / 60,
		AvoidsHazards: c.avoids,
		Type:          c.shelter.Type,
		Capacity:      c.shelter.Capacity,
		People:        in.People,
	}
	f.HeightGainM, f.HasHeight = heightGain(originHeight, c.height)
	if len(in.Needs) > 0 && len(c.shelter.Facilities) == 0 {
		f.FacilitiesUnknown = true
	} else {
		f.NeedsMet, f.NeedsMissing, f.MissingCritical, f.MissingOther = matchNeeds(c.shelter.Facilities, in.Needs)
	}
	if in.Heading != nil && geo.Haversine(origin.Lat, origin.Lng, c.shelter.Lat, c.shelter.Lng) >= HeadingMinDistanceM {
		f.HasHeading = true
		f.HeadingDiffDeg = angleDiffDeg(bearingDeg(origin, Point{Lat: c.shelter.Lat, Lng: c.shelter.Lng}), *in.Heading)
	}
	return f
}

func matchNeeds(facilities, needs []string) (met, missing []string, critical, other int) {
	for _, need := range needs {
		if slices.ContainsFunc(facilities, func(h string) bool { return strings.EqualFold(strings.TrimSpace(h), need) }) {
			met = append(met, need)
			continue
		}
		missing = append(missing, need)
		if criticalNeeds[need] {
			critical++
		} else {
			other++
		}
	}
	return met, missing, critical, other
}

func CleanNeeds(items []string) ([]string, error) {
	if len(items) == 0 {
		return nil, nil
	}
	var out []string
	for _, raw := range items {
		n := strings.ToLower(strings.TrimSpace(raw))
		if !slices.Contains(Needs, n) {
			return nil, ErrBadNeeds
		}
		if !slices.Contains(out, n) {
			out = append(out, n)
		}
	}
	if len(out) > MaxNeeds {
		return nil, ErrBadNeeds
	}
	return out, nil
}

func ParseNeeds(raw string) ([]string, error) {
	return CleanNeeds(strings.Split(raw, ","))
}

func NormalizeHeading(deg float64) (float64, bool) {
	if math.IsNaN(deg) || math.IsInf(deg, 0) || deg < 0 || deg > 360 {
		return 0, false
	}
	if deg == 360 {
		return 0, true
	}
	return deg, true
}

func bearingDeg(from, to Point) float64 {
	rad := math.Pi / 180
	lat1, lat2, dLng := from.Lat*rad, to.Lat*rad, (to.Lng-from.Lng)*rad
	y := math.Sin(dLng) * math.Cos(lat2)
	x := math.Cos(lat1)*math.Sin(lat2) - math.Sin(lat1)*math.Cos(lat2)*math.Cos(dLng)
	return math.Mod(math.Atan2(y, x)/rad+360, 360)
}

func angleDiffDeg(a, b float64) float64 {
	d := math.Mod(math.Abs(a-b), 360)
	if d > 180 {
		d = 360 - d
	}
	return d
}

func hazardAhead(rings []Ring, origin Point, heading float64) (float64, bool) {
	limitM := HeadingHazardKm * 1000
	bestM, found := 0.0, false
	for _, r := range rings {
		n := len(r)
		for i := range r {
			a, b := r[i], r[(i+1)%n]
			lenM := geo.Haversine(a[1], a[0], b[1], b[0])
			midM := geo.Haversine(origin.Lat, origin.Lng, (a[1]+b[1])/2, (a[0]+b[0])/2)
			if midM-lenM/2 > limitM {
				continue
			}
			steps := min(max(int(math.Ceil(lenM/hazardSampleM)), 1), hazardMaxSteps)
			for k := 0; k <= steps; k++ {
				t := float64(k) / float64(steps)
				p := Point{Lat: a[1] + (b[1]-a[1])*t, Lng: a[0] + (b[0]-a[0])*t}
				m := geo.Haversine(origin.Lat, origin.Lng, p.Lat, p.Lng)
				if m > limitM || m < 1 || (found && m >= bestM) {
					continue
				}
				if angleDiffDeg(bearingDeg(origin, p), heading) > HeadingHazardConeDeg {
					continue
				}
				bestM, found = m, true
			}
		}
	}
	return bestM / 1000, found
}
