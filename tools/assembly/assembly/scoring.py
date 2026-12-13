import math

from . import zones
from .config import CAPACITY_TAG_NON_SHELTER_KINDS, KIND_TABLE


def clamp(value, low=0.0, high=1.0):
    return max(low, min(high, value))


def ramp(value, start, end):
    if end == start:
        return 1.0 if value >= end else 0.0
    return clamp((value - start) / (end - start))


def summit_score(distance, points):
    if distance <= points[0][0]:
        return points[0][1]
    for i in range(1, len(points)):
        d0, s0 = points[i - 1]
        d1, s1 = points[i]
        if distance <= d1:
            return s0 + (s1 - s0) * (distance - d0) / (d1 - d0)
    return points[-1][1]


def area_score(area, params, footprint=False):
    if area is None:
        return params["area_unknown_score"]
    if footprint:
        low = params["footprint_min_m2"]
        high = params["footprint_full_score_m2"]
        factor = params["footprint_score_factor"]
    else:
        low = params["area_min_m2"]
        high = params["area_full_score_m2"]
        factor = 1.0
    if area <= low:
        return 0.0
    return factor * clamp(math.log(area / low) / math.log(high / low))


def river_score(f, params):
    parts = []
    ld = f["lahar_river_dist_m"]
    if ld is not None:
        parts.append(ramp(ld, params["lahar_river_buffer_hard_m"], params["lahar_river_buffer_soft_m"]))
    rd = f["river_dist_m"]
    if rd is not None:
        parts.append(ramp(rd, params["river_buffer_hard_m"], params["river_buffer_soft_m"]))
    return min(parts) if parts else 1.0


def slope_score(slope, params):
    if slope is None:
        return params["slope_unknown_score"]
    return 1.0 - ramp(slope, params["slope_soft_start_deg"], params["slope_reject_deg"])


def access_score(distance, params):
    if distance is None:
        return 0.0
    return 1.0 - ramp(distance, params["road_full_score_m"], params["road_max_m"])


def tall_score(distance, params):
    if distance is None:
        return 1.0
    return ramp(distance, params["tall_zero_score_m"], params["tall_full_score_m"])


def demand_score(count, params):
    return clamp(count / float(params["demand_full_score_buildings"]))


def score_candidate(params, cand, f):
    parts = {
        "kind": KIND_TABLE[cand["kind"]]["suit"],
        "area": area_score(f["area_m2"], params, cand["covered"]),
        "river": river_score(f, params),
        "slope": slope_score(f["slope_deg"], params),
        "summit": summit_score(zones.margin_m(params, f["summit_dist_m"], f["summit_bearing_deg"]), params["summit_margin_score_points"]),
        "access": access_score(f["road_dist_m"], params),
        "tall": tall_score(f["tall_building_dist_m"], params),
        "demand": demand_score(f["buildings_near"], params),
    }
    weights = params["weights"]
    total = sum(weights[k] * parts[k] for k in weights)
    return clamp(total), parts


def km(value):
    return ("%.1f" % (value / 1000.0)).replace(".", ",")


def num(value):
    return str(int(round(value)))


PROXY_WARNING = "Bahaya lahar, banjir, dan longsor hanya perkiraan dari data OSM dan SRTM, bukan peta bahaya resmi"


def explain(params, cand, f, name_source, capacity_source, capacity_flag=None):
    reasons = []
    warnings = [PROXY_WARNING]
    if cand["source_tag"]:
        reasons.append("Ditandai OSM sebagai titik kumpul (emergency=assembly_point)")
    area = f["area_m2"]
    if area is None:
        warnings.append("Luas lapangan tidak diketahui")
    else:
        if cand["covered"]:
            reasons.append("Luas bangunan %s m2 (poligon OSM)" % num(area))
            warnings.append("Hanya luas bangunan yang diketahui, halaman tidak")
        else:
            reasons.append("Luas lahan %s m2 (poligon OSM)" % num(area))
    d = f["summit_dist_m"]
    reasons.append("Jarak ke puncak Merapi %s km" % km(d))
    if f["hazard_zone"] == zones.ZONE_PEAK_SECTOR:
        warnings.append("Dalam zona puncak Awas 2010 (radius 20 km, sektor barat daya sampai selatan)")
    ld = f["lahar_river_dist_m"]
    rd = f["river_dist_m"]
    near_river = False
    if ld is not None and ld < params["lahar_river_buffer_soft_m"]:
        warnings.append("Dekat sungai hulu Merapi (%s m)" % num(ld))
        near_river = True
    elif rd is not None and rd < params["river_buffer_soft_m"]:
        warnings.append("Dekat sungai (%s m)" % num(rd))
        near_river = True
    height = f["height_above_river_m"]
    low_lying = height is not None and rd is not None and f["river_class"] != "canal" and rd < params["low_lying_distance_m"] and height < params["low_lying_height_m"]
    if low_lying:
        if height <= 0:
            warnings.append("Dataran rendah dekat sungai (tidak lebih tinggi dari sungai terdekat menurut SRTM)")
        else:
            warnings.append("Dataran rendah dekat sungai (sekitar %s m di atas sungai menurut SRTM)" % num(height))
    if rd is None:
        reasons.append("Tidak ada sungai OSM dalam %s m" % num(params["river_search_m"]))
    elif not near_river and not low_lying:
        reasons.append("Sungai OSM terdekat %s m" % num(rd))
    slope = f["slope_deg"]
    if slope is None:
        warnings.append("Data lereng tidak tersedia")
    elif slope >= params["slope_warn_deg"]:
        warnings.append("Lereng curam (%s derajat)" % num(slope))
    else:
        reasons.append("Lereng sekitar %s derajat (SRTM, perkiraan kasar)" % ("%.1f" % slope).replace(".", ","))
    rdist = f["road_dist_m"]
    if rdist is None:
        warnings.append("Tidak ada jalan dalam jangkauan")
    elif rdist > params["road_warn_m"]:
        warnings.append("Jauh dari jalan (%s m)" % num(rdist))
    else:
        reasons.append("Dekat jalan (%s m)" % num(rdist))
    tall = f["tall_building_dist_m"]
    if tall is not None and tall < params["tall_warn_m"]:
        warnings.append("Dekat bangunan bertingkat (%s m)" % num(tall))
    if f["buildings_near"] >= params["demand_min_buildings"]:
        reasons.append("%d bangunan dalam %s m" % (f["buildings_near"], num(params["demand_radius_m"])))
    if name_source == "osm:disambiguated":
        warnings.append("Nama OSM kembar, ditambah lokasi terdekat agar berbeda")
    elif name_source != "osm":
        warnings.append("Nama diturunkan dari lokasi, bukan nama OSM")
    tag = cand["osm_capacity"]
    if capacity_flag == "ignored_kind":
        warnings.append("Tag kapasitas OSM (%s) diabaikan, untuk sekolah dan tempat ibadah biasanya berarti murid atau jamaah" % tag)
    elif capacity_flag == "ignored_implausible":
        warnings.append("Tag kapasitas OSM (%s) diabaikan, tidak masuk akal untuk luas lahan" % tag)
    if capacity_source == "osm:capacity":
        warnings.append("Kapasitas dari tag OSM (%s), arti tag belum diverifikasi" % tag)
    elif capacity_source == "derived:area":
        warnings.append("Kapasitas perkiraan dari luas, belum diverifikasi")
    elif capacity_source is None:
        warnings.append("Kapasitas tidak diketahui")
    return reasons, warnings


def estimate_capacity(params, cand, f):
    area = f["area_m2"]
    derived = None
    if area is not None:
        fraction = params["usable_fraction_covered"] if cand["covered"] else params["usable_fraction_open"]
        derived = min(params["capacity_cap"], max(int(math.floor(area * fraction / params["m2_per_person"])), 0))
    tag = cand["osm_capacity"]
    flag = None
    if tag is not None and int(tag) > 0:
        tag = int(tag)
        if cand["kind"] in CAPACITY_TAG_NON_SHELTER_KINDS:
            flag = "ignored_kind"
        elif derived is not None and tag > derived:
            flag = "ignored_implausible"
        else:
            return min(tag, params["capacity_cap"]), "osm:capacity", None
    if derived is None:
        return 0, None, flag
    return derived, "derived:area", flag
