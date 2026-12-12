import hashlib
import json
import re
from datetime import datetime, timedelta, timezone

from ..errors import DatasetError, SourceLimitExceeded
from ..store import RAW_DROP_KEYS
from ..util import clean_value, in_bbox, normalize_token, valid_latlng

SOURCE = "diy"
LICENSE = "Not specified (BPBD DIY via Geoportal DIY). Confirm before redistribution"
DEFAULT_BASE = "https://geoportal.jogjaprov.go.id/server/rest/services/BPBD/34_BPBD_TITIKBENCANA_2025_PT/FeatureServer/0/query"

META = {
    "name": SOURCE,
    "title": "Geoportal DIY, BPBD DIY disaster points 2025 (ArcGIS FeatureServer)",
    "url": "https://geoportal.jogjaprov.go.id/server/rest/services/BPBD",
    "license": "Not specified (layer copyright: BPBD DIY, Dinas Pertanahan dan Tata Ruang DIY)",
    "attribution": "Data: Badan Penanggulangan Bencana Daerah DIY, Dinas Pertanahan dan Tata Ruang DIY via Geoportal DIY.",
    "terms_note": (
        "No robots.txt (404), no token. Licence unverified: confirm with BPBD DIY before redistribution. "
        "Free-text fields (ket_detail, tindak_ljt, rekomendas, pngn_akhir) and personnel counts are not stored."
    ),
    "restricted": False,
    "min_interval": 3.0,
}

KEEP = ("kategori", "bcn_non", "kal_kel", "kap_kem", "penyebab", "pemicu", "jumlah", "nominal")
_DATE = re.compile(r"^\s*(\d{1,2})/(\d{1,2})/(\d{4})\s*$")
_TIME = re.compile(r"(\d{1,2})[:.](\d{2})")
WIB = timezone(timedelta(hours=7))


def parse_timestamp(date_text, time_text):
    match = _DATE.match(date_text) if isinstance(date_text, str) else None
    if not match:
        return None
    day, month, year = int(match.group(1)), int(match.group(2)), int(match.group(3))
    hour = minute = 0
    tmatch = _TIME.search(time_text) if isinstance(time_text, str) else None
    if tmatch:
        hour, minute = int(tmatch.group(1)), int(tmatch.group(2))
    try:
        return int(datetime(year, month, day, hour, minute, tzinfo=WIB).timestamp())
    except ValueError:
        return None


def time_precision(time_text):
    tmatch = _TIME.search(time_text) if isinstance(time_text, str) else None
    if not tmatch:
        return "day"
    if int(tmatch.group(1)) == 0 and int(tmatch.group(2)) == 0:
        return "day"
    return "minute"


def local_date(date_text):
    match = _DATE.match(date_text) if isinstance(date_text, str) else None
    if not match:
        return None
    day, month, year = int(match.group(1)), int(match.group(2)), int(match.group(3))
    try:
        return datetime(year, month, day).strftime("%Y-%m-%d")
    except ValueError:
        return None


def _first_present(attrs, geometry, key):
    value = attrs.get(key)
    if value is None:
        value = geometry.get(key)
    return value


def parse_feature(feature):
    if not isinstance(feature, dict):
        return None
    attrs = feature.get("attributes")
    if not isinstance(attrs, dict):
        attrs = {}
    geometry = feature.get("geometry")
    if not isinstance(geometry, dict):
        geometry = {}
    lng = _first_present(attrs, geometry, "x")
    lat = _first_present(attrs, geometry, "y")
    if not valid_latlng(lat, lng):
        return None
    ident = None
    for key in ("OBJECTID", "objectid", "FID", "fid", "ObjectId"):
        if attrs.get(key) is not None:
            ident = str(attrs[key])
            break
    if ident is None:
        stable = {k: v for k, v in attrs.items() if k.lower() not in RAW_DROP_KEYS}
        digest = hashlib.sha256(json.dumps(stable, sort_keys=True, default=str).encode("utf-8")).hexdigest()
        ident = "h" + digest[:16]
    props = {}
    for key in KEEP:
        value = clean_value(attrs.get(key))
        if value is not None:
            props[key] = value
    type_text = clean_value(attrs.get("jns_kjdn"))
    type_text = normalize_token(type_text) if isinstance(type_text, str) else None
    if type_text is None:
        kategori = clean_value(attrs.get("kategori"))
        type_text = normalize_token(kategori) if isinstance(kategori, str) else None
        if type_text == "default":
            type_text = None
    region = clean_value(attrs.get("kab_kot"))
    waktu = attrs.get("waktu")
    return {
        "source_id": ident,
        "type": type_text or "unknown",
        "start_ts": parse_timestamp(attrs.get("tanggal"), waktu),
        "start_date": local_date(attrs.get("tanggal")),
        "ts_precision": time_precision(waktu),
        "lat": float(lat),
        "lng": float(lng),
        "region": region if isinstance(region, str) else None,
        "props": props,
    }


def parse_response(data):
    out = []
    features = data.get("features") if isinstance(data, dict) else None
    for feature in features if isinstance(features, list) else []:
        parsed = parse_feature(feature)
        if parsed:
            out.append(parsed)
    return out


def collect(client, store, bbox, limits):
    url = limits.get("base_url") or DEFAULT_BASE
    page = limits["diy_page_size"]
    max_pages = limits["diy_max_pages"]
    max_events = limits["max_events"]
    offset = 0
    total = 0
    pages = 0
    while True:
        data = client.fetch(
            url,
            {
                "where": "1=1",
                "outFields": "*",
                "outSR": 4326,
                "geometry": "%s,%s,%s,%s" % bbox,
                "geometryType": "esriGeometryEnvelope",
                "inSR": 4326,
                "spatialRel": "esriSpatialRelIntersects",
                "resultRecordCount": page,
                "resultOffset": offset,
                "f": "json",
            },
            source=SOURCE,
            min_interval=META["min_interval"],
        ).json()
        if not isinstance(data, dict):
            raise DatasetError("arcgis returned an unexpected payload")
        if "error" in data:
            error = data["error"]
            message = error.get("message") if isinstance(error, dict) else error
            raise DatasetError("arcgis error: %s" % message)
        events = parse_response(data)
        with store.transaction():
            for event in events:
                if not in_bbox(event["lat"], event["lng"], bbox):
                    continue
                store.upsert_event(
                    SOURCE,
                    event["source_id"],
                    event["type"],
                    start_ts=event["start_ts"],
                    lat=event["lat"],
                    lng=event["lng"],
                    region=event["region"],
                    props=event["props"],
                    license=LICENSE,
                    start_date=event["start_date"],
                    ts_precision=event["ts_precision"],
                )
                total += 1
        features = data.get("features")
        raw = len(features) if isinstance(features, list) else 0
        pages += 1
        if total > max_events:
            raise SourceLimitExceeded("diy produced more than %d events" % max_events)
        if not data.get("exceededTransferLimit") or raw == 0:
            break
        if pages >= max_pages:
            raise SourceLimitExceeded("diy needs more than %d pages" % max_pages)
        offset += raw
    return {"events": total, "pages": pages}
