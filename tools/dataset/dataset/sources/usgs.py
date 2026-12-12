import logging
import time
import urllib.parse
from datetime import datetime, timezone

from ..errors import SourceLimitExceeded
from ..util import expand_bbox, leading_float, normalize_token, valid_latlng

SOURCE = "usgs"
LICENSE = "Public domain (USGS)"
DEFAULT_BASE = "https://earthquake.usgs.gov/fdsnws/event/1/"

META = {
    "name": SOURCE,
    "title": "USGS ComCat earthquake catalogue",
    "url": DEFAULT_BASE,
    "license": "Public domain (U.S. Government work)",
    "attribution": "Earthquake data: U.S. Geological Survey (USGS) ComCat. Credit appreciated.",
    "terms_note": (
        "No key, no login, robots.txt absent (404). Query cap 20000 events, paged by year when larger than one page. "
        "Only 6 events fall inside the bbox itself, so a buffer around the bbox is queried."
    ),
    "restricted": False,
    "min_interval": 2.0,
}

log = logging.getLogger("dataset.usgs")

PROP_KEYS = ("magType", "net", "sig", "status", "tsunami", "felt", "cdi", "mmi", "alert", "nst", "gap", "dmin", "rms", "url", "title")

def _utc_date(seconds):
    return datetime.fromtimestamp(seconds, tz=timezone.utc).strftime("%Y-%m-%d")


def parse_feature(feature):
    if not isinstance(feature, dict):
        return None
    props = feature.get("properties")
    if not isinstance(props, dict):
        props = {}
    geometry = feature.get("geometry")
    coords = geometry.get("coordinates") if isinstance(geometry, dict) else None
    if not isinstance(coords, (list, tuple)) or len(coords) < 2 or feature.get("id") is None:
        return None
    lng = leading_float(coords[0])
    lat = leading_float(coords[1])
    if lng is None or lat is None or not valid_latlng(lat, lng):
        return None
    millis = props.get("time")
    start_ts = None
    if isinstance(millis, (int, float)) and not isinstance(millis, bool):
        try:
            start_ts = int(millis // 1000)
            _utc_date(start_ts)
        except (ValueError, OverflowError, OSError):
            start_ts = None
    depth = leading_float(coords[2]) if len(coords) > 2 else None
    magnitude = props.get("mag")
    return {
        "source_id": str(feature["id"]),
        "type": normalize_token(props.get("type")) or "earthquake",
        "start_ts": start_ts,
        "start_date": _utc_date(start_ts) if start_ts is not None else None,
        "lat": lat,
        "lng": lng,
        "magnitude": leading_float(magnitude),
        "mag_type": props.get("magType") if isinstance(props.get("magType"), str) and props.get("magType") else None,
        "depth_km": depth,
        "region": props.get("place") if isinstance(props.get("place"), str) else None,
        "props": {k: props[k] for k in PROP_KEYS if props.get(k) is not None},
    }


def parse_collection(data, stats=None):
    out = []
    features = data.get("features") if isinstance(data, dict) else None
    for feature in features or []:
        parsed = parse_feature(feature)
        if parsed:
            out.append(parsed)
        else:
            if stats is not None:
                stats["skipped"] = stats.get("skipped", 0) + 1
            ident = feature.get("id") if isinstance(feature, dict) else None
            log.warning("usgs skipped malformed feature %r", ident)
    return out


def _count(response):
    try:
        data = response.json()
    except ValueError:
        return int(response.text().strip())
    if isinstance(data, dict):
        return int(data["count"])
    return int(data)


def collect(client, store, bbox, limits):
    base = limits.get("base_url") or DEFAULT_BASE
    if not base.endswith("/"):
        base += "/"
    area = expand_bbox(bbox, limits["buffer_deg"])
    page = limits["usgs_page_size"]
    this_year = time.gmtime(store.epoch()).tm_year
    first_year = limits["usgs_start_year"]

    def params(start, end, extra=None):
        p = {
            "minlongitude": "%.4f" % area[0],
            "minlatitude": "%.4f" % area[1],
            "maxlongitude": "%.4f" % area[2],
            "maxlatitude": "%.4f" % area[3],
            "starttime": start,
            "endtime": end,
            "minmagnitude": limits["usgs_min_magnitude"],
            "orderby": "time-asc",
            "format": "geojson",
        }
        if extra:
            p.update(extra)
        return p

    start_all = "%04d-01-01" % first_year
    end_all = "%04d-01-01" % (this_year + 1)
    total = _count(
        client.fetch(
            urllib.parse.urljoin(base, "count"),
            params(start_all, end_all),
            source=SOURCE,
            min_interval=META["min_interval"],
        )
    )
    if total > limits["max_events"]:
        raise SourceLimitExceeded("usgs reports %d events, limit %d" % (total, limits["max_events"]))
    stored = 0
    query_url = urllib.parse.urljoin(base, "query")
    if total == 0:
        return {"events": 0, "reported": 0}
    batches = []
    if total <= page:
        batches.append((start_all, end_all))
    else:
        for year in range(first_year, this_year + 1):
            batches.append(("%04d-01-01" % year, "%04d-01-01" % (year + 1)))
    stats = {"skipped": 0}
    for start, end in batches:
        offset = 1
        while True:
            data = client.fetch(
                query_url,
                params(start, end, {"limit": page, "offset": offset}),
                source=SOURCE,
                min_interval=META["min_interval"],
            ).json()
            events = parse_collection(data, stats)
            raw = len(data.get("features") or []) if isinstance(data, dict) else 0
            with store.transaction():
                for event in events:
                    store.upsert_event(
                        SOURCE,
                        event["source_id"],
                        event["type"],
                        start_ts=event["start_ts"],
                        lat=event["lat"],
                        lng=event["lng"],
                        magnitude=event["magnitude"],
                        depth_km=event["depth_km"],
                        region=event["region"],
                        props=event["props"],
                        license=LICENSE,
                        start_date=event["start_date"],
                        ts_precision="second",
                        mag_type=event["mag_type"],
                    )
            stored += len(events)
            if raw < page:
                break
            offset += page
    return {"events": stored, "reported": total, "skipped": stats["skipped"]}
