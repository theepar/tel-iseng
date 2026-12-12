import re

from ..errors import SourceLimitExceeded
from ..util import CAPACITY_MAX, bbox_intersects, geometry_bbox, haversine_km, in_bbox, leading_int, valid_latlng

SOURCE = "sleman"
LICENSE = "Not specified by owner (BPBD Kab. Sleman). Confirm before redistribution"
DEFAULT_BASE = "https://geoportal.slemankab.go.id/geoserver/ows"

LAYERS = (
    ("barak", "place", "geonode:a__3404_50kb_pt_sebaran_barak_pengungsian_2020", "barak"),
    ("titik_kumpul", "place", "geonode:a__3404_50kb_pt_sebaran_titik_kumpul_2020", "titik_kumpul"),
    ("ews", "place", "geonode:a__3404_50kb_pt_sebaran_ews_sleman_2018_2020", "ews"),
    ("jalur_evakuasi", "zone", "geonode:a__3404_50kb_ln_jaringan_jalan_evakuasi_2020", "evacuation_route"),
    ("krb_i", "zone", "geonode:krb_i_merapi_ar", "krb_1"),
    ("krb_ii", "zone", "geonode:krb_ii_merapi_ar", "krb_2"),
    ("krb_iii", "zone", "geonode:krb_iii_merapi_ar", "krb_3"),
)

META = {
    "name": SOURCE,
    "title": "Sleman Geoportal (BPBD Kab. Sleman): barak, titik kumpul, EWS, jalur evakuasi, KRB Merapi",
    "url": "https://geoportal.slemankab.go.id/",
    "license": "Not specified (ISO metadata: original author did not specify a license)",
    "attribution": "Data: BPBD Kabupaten Sleman via Geoportal Kabupaten Sleman (geoportal.slemankab.go.id).",
    "terms_note": (
        "Licence unclear: get written confirmation from BPBD Sleman (bpbd@slemankab.go.id) before redistribution "
        "or model publication. robots.txt allows /geoserver/ows. 2020 snapshot, collect once. "
        "Covers Sleman only. EWS guard names are dropped."
    ),
    "restricted": False,
    "min_interval": 3.0,
}

_KRB = re.compile(r"(non\s*krb|krb\s*(?:iii|ii|i)(?![a-z]))[^\d<>]*?\s*([<>]=?)?\s*(\d+(?:[.,]\d+)?)\s*km", re.I)
SNAPSHOT_DATE = "2020"
SUMMIT_LAT = -7.5407
SUMMIT_LNG = 110.4457
_ROMAN = {"i": 1, "ii": 2, "iii": 3}


def parse_krb_label(text):
    if not text:
        return None, None, None
    match = _KRB.search(str(text))
    if not match:
        return None, None, None
    label = re.sub(r"\s+", "", match.group(1)).lower()
    if label.startswith("non"):
        zone = "non_krb"
    else:
        zone = "krb_%d" % _ROMAN[label[3:]]
    return zone, float(match.group(3).replace(",", ".")), match.group(2)


def parse_krb_radius(text):
    zone, radius, bound = parse_krb_label(text)
    if bound:
        return zone, None
    return zone, radius


def _point(feature):
    geometry = feature.get("geometry")
    if not isinstance(geometry, dict) or geometry.get("type") != "Point":
        return None
    coords = geometry.get("coordinates")
    if not isinstance(coords, (list, tuple)) or len(coords) < 2 or not valid_latlng(coords[1], coords[0]):
        return None
    return float(coords[1]), float(coords[0])


def _feature_id(feature, layer):
    props = feature.get("properties")
    if not isinstance(props, dict):
        props = {}
    value = feature.get("id")
    if value is None:
        value = props.get("ogc_fid", props.get("objectid"))
    if value is None:
        return None
    return "%s:%s" % (layer, value)


def parse_barak(feature):
    point = _point(feature)
    props = feature.get("properties")
    if not isinstance(props, dict):
        props = {}
    if point is None:
        return None
    zone, radius, bound = parse_krb_label(props.get("krb_radius"))
    facilities = {
        k: props[k] for k in ("mck", "air", "listrik", "gudang_log", "lapangan", "kondisi") if props.get(k)
    }
    tags = {
        "status": props.get("status"),
        "krb_radius_raw": props.get("krb_radius"),
        "capacity_raw": props.get("kapasitas"),
        "summit_km": round(haversine_km(point[0], point[1], SUMMIT_LAT, SUMMIT_LNG), 2),
    }
    if zone:
        tags["krb_zone"] = zone
        if bound:
            tags["radius_km_bound"] = radius
            tags["radius_km_censored"] = bound
        else:
            tags["radius_km"] = radius
    return {
        "name": props.get("namobj"),
        "lat": point[0],
        "lng": point[1],
        "capacity": leading_int(props.get("kapasitas"), CAPACITY_MAX),
        "capacity_source": "sleman:kapasitas",
        "capacity_unit": "people",
        "facilities": facilities,
        "address": props.get("alamat"),
        "tags": tags,
    }


def parse_titik_kumpul(feature):
    point = _point(feature)
    props = feature.get("properties")
    if not isinstance(props, dict):
        props = {}
    if point is None:
        return None
    return {
        "name": props.get("namobj"),
        "lat": point[0],
        "lng": point[1],
        "capacity": None,
        "facilities": None,
        "address": None,
        "tags": {"toponim": props.get("toponim"), "sumber": props.get("sumber")},
    }


def parse_ews(feature):
    point = _point(feature)
    props = feature.get("properties")
    if not isinstance(props, dict):
        props = {}
    if point is None:
        return None
    return {
        "name": props.get("nama_ews"),
        "lat": point[0],
        "lng": point[1],
        "capacity": None,
        "facilities": None,
        "address": ", ".join(p for p in (props.get("desa"), props.get("kecamatan")) if p) or None,
        "tags": {"jenis_ews": props.get("jenis_ews"), "kondisi": props.get("kondisi"), "tahun": props.get("tahun")},
    }


PLACE_PARSERS = {"barak": parse_barak, "titik_kumpul": parse_titik_kumpul, "ews": parse_ews}
ZONE_DROP = {"penjaga", "srs_id", "koord_x", "koord_y"}


def collect(client, store, bbox, limits):
    base = limits.get("base_url") or DEFAULT_BASE
    cap = limits["max_features"]
    counts = {}
    skipped = 0
    for layer, shape, typename, kind in LAYERS:
        data = client.fetch(
            base,
            {
                "service": "WFS",
                "version": "1.0.0",
                "request": "GetFeature",
                "typename": typename,
                "outputFormat": "json",
                "srsName": "EPSG:4326",
                "maxFeatures": cap + 1,
            },
            source=SOURCE,
            min_interval=META["min_interval"],
        ).json()
        features = data.get("features") or []
        if len(features) > cap:
            raise SourceLimitExceeded("%s returned more than %d features" % (layer, cap))
        stored = 0
        with store.transaction():
            for feature in features:
                if not isinstance(feature, dict):
                    continue
                fid = _feature_id(feature, layer)
                if fid is None:
                    continue
                if shape == "place":
                    parsed = PLACE_PARSERS[layer](feature)
                    if parsed is None or not in_bbox(parsed["lat"], parsed["lng"], bbox):
                        continue
                    store.upsert_place(
                        SOURCE,
                        fid,
                        kind,
                        parsed["name"],
                        parsed["lat"],
                        parsed["lng"],
                        capacity=parsed["capacity"],
                        facilities=parsed["facilities"],
                        address=parsed["address"],
                        tags=parsed["tags"],
                        license=LICENSE,
                        snapshot_date=SNAPSHOT_DATE,
                        capacity_unit=parsed.get("capacity_unit"),
                        capacity_source=parsed.get("capacity_source"),
                    )
                else:
                    geometry = feature.get("geometry")
                    box = geometry_bbox(geometry)
                    if box is None or not bbox_intersects(box, bbox):
                        continue
                    raw_props = feature.get("properties")
                    props = {k: v for k, v in (raw_props if isinstance(raw_props, dict) else {}).items() if k not in ZONE_DROP}
                    name = props.get("namobj") or props.get("nama") or props.get("nm_ruas")
                    try:
                        store.upsert_hazard_zone(SOURCE, fid, name, kind, geometry, props=props, license=LICENSE)
                    except ValueError:
                        skipped += 1
                        continue
                stored += 1
        counts[layer] = stored
    with store.transaction():
        counts["duplicates"] = store.mark_duplicate_places(SOURCE)
    counts["skipped"] = skipped
    return counts
