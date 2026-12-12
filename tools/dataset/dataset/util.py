import calendar
import math
import re
import time


def utc_iso(ts=None):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() if ts is None else ts))


def parse_iso(text):
    return calendar.timegm(time.strptime(text, "%Y-%m-%dT%H:%M:%SZ"))


_INT = re.compile(r"\s*(\d{1,3}(?:[.,]\d{3})+(?!\d)|\d+)")
_FLOAT_THOUSANDS = re.compile(r"\s*(-?\d{1,3}(?:,\d{3})+(?![\d,]))(?:\.(\d+))?")
_FLOAT = re.compile(r"\s*(-?\d+(?:[.,]\d+)?)")

ELEVATION_RANGE = (-10.0, 4000.0)
CAPACITY_MAX = 100000


def leading_int(value, maximum=None):
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        if isinstance(value, float) and not math.isfinite(value):
            return None
        number = int(value)
    else:
        match = _INT.match(str(value))
        if not match:
            return None
        number = int(re.sub(r"[.,]", "", match.group(1)))
    if number <= 0:
        return None
    if maximum is not None and number > maximum:
        return None
    return number


def leading_float(value):
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value) if math.isfinite(value) else None
    text = str(value)
    thousands = _FLOAT_THOUSANDS.match(text)
    if thousands:
        number = float(thousands.group(1).replace(",", "") + ("." + thousands.group(2) if thousands.group(2) else ""))
        return number if math.isfinite(number) else None
    match = _FLOAT.match(text)
    if not match:
        return None
    number = float(match.group(1).replace(",", "."))
    return number if math.isfinite(number) else None


def plausible_elevation(value, bounds=ELEVATION_RANGE):
    number = leading_float(value)
    if number is None or number < bounds[0] or number > bounds[1]:
        return None
    return number


def normalize_token(value):
    if value is None:
        return None
    text = re.sub(r"[\s\-]+", "_", str(value).strip().lower())
    text = re.sub(r"_+", "_", text).strip("_")
    return text or None


PLACEHOLDERS = frozenset({"", "-", "--", "---", "n/a", "na", "null", "none"})


def clean_value(value):
    if value is None:
        return None
    if isinstance(value, str):
        text = value.strip()
        if text.lower() in PLACEHOLDERS:
            return None
        return text
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


HAZARD_BY_TYPE = {
    "earthquake": "earthquake",
    "gempa_bumi": "earthquake",
    "quarry_blast": "explosion",
    "explosion": "explosion",
    "nuclear_explosion": "explosion",
    "mining_explosion": "explosion",
    "rock_burst": "explosion",
    "volcanic_eruption": "volcanic_eruption",
    "erupsi": "volcanic_eruption",
    "letusan_gunung_api": "volcanic_eruption",
    "banjir": "flood",
    "banjir_bandang": "flood",
    "tanah_longsor": "landslide",
    "longsor": "landslide",
    "angin_kencang": "extreme_weather",
    "angin_puting_beliung": "extreme_weather",
    "cuaca_ekstrem": "extreme_weather",
    "pohon_tumbang": "extreme_weather",
    "kebakaran_bangunan": "fire",
    "kebakaran_hutan": "fire",
    "kebakaran": "fire",
    "kekeringan": "drought",
    "bangunan_roboh": "structural_collapse",
    "laka_sungai": "accident",
    "laka_transportasi": "accident",
    "penyelamatan_hewan": "other",
}


def hazard_of(event_type):
    token = normalize_token(event_type)
    if token is None:
        return "other"
    return HAZARD_BY_TYPE.get(token, "other")


ROLE_BY_KIND = {
    "barak": "shelter",
    "shelter": "shelter",
    "titik_kumpul": "assembly",
    "assembly_point": "assembly",
    "ews": "siren",
}


def role_of(kind):
    return ROLE_BY_KIND.get(kind, "facility")


def valid_latlng(lat, lng):
    try:
        lat = float(lat)
        lng = float(lng)
    except (TypeError, ValueError):
        return False
    return math.isfinite(lat) and math.isfinite(lng) and -90 <= lat <= 90 and -180 <= lng <= 180


def in_bbox(lat, lng, bbox):
    return bbox[0] <= lng <= bbox[2] and bbox[1] <= lat <= bbox[3]


def expand_bbox(bbox, degrees):
    return (bbox[0] - degrees, bbox[1] - degrees, bbox[2] + degrees, bbox[3] + degrees)


def bbox_intersects(a, b):
    return a[0] <= b[2] and a[2] >= b[0] and a[1] <= b[3] and a[3] >= b[1]


def geometry_bbox(geometry):
    points = []

    def walk(node):
        if isinstance(node, (list, tuple)):
            if len(node) >= 2 and all(isinstance(v, (int, float)) for v in node[:2]):
                points.append((float(node[0]), float(node[1])))
            else:
                for child in node:
                    walk(child)

    if not isinstance(geometry, dict):
        return None
    walk(geometry.get("coordinates"))
    if not points:
        return None
    lons = [p[0] for p in points]
    lats = [p[1] for p in points]
    return (min(lons), min(lats), max(lons), max(lats))


def haversine_km(lat1, lng1, lat2, lng2):
    radius = 6371.0088
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dphi = p2 - p1
    dlmb = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlmb / 2) ** 2
    return 2 * radius * math.asin(math.sqrt(a))


def parse_bbox(text):
    parts = [float(p) for p in text.split(",")]
    if len(parts) != 4 or parts[0] >= parts[2] or parts[1] >= parts[3]:
        raise ValueError("bbox must be lon_min,lat_min,lon_max,lat_max")
    return tuple(parts)
