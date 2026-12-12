from datetime import datetime, timezone

from ..util import expand_bbox, in_bbox, leading_float, valid_latlng

SOURCE = "bmkg"
LICENSE = "No formal open licence, credit BMKG"
DEFAULT_BASE = "https://www.bmkg.go.id/publik/gempa"

FEEDS = (
    ("latest", ""),
    ("m5", "/m5"),
    ("felt", "/dirasakan"),
)

META = {
    "name": SOURCE,
    "title": "BMKG earthquake feeds (latest, M5.0+, felt)",
    "url": "https://www.bmkg.go.id/data/gempabumi",
    "license": "No formal open licence. Credit to BMKG is mandatory",
    "attribution": "Sumber data: Badan Meteorologi, Klimatologi, dan Geofisika (BMKG). Show this credit in the app.",
    "terms_note": (
        "Official limit 60 requests per minute per IP, responses cached 60 s. Rolling feeds only (1, 15 and 15 events), "
        "so this source is a forward archive: run it regularly. Redistribution of derived datasets: confirm with BMKG PPID."
    ),
    "restricted": False,
    "min_interval": 2.0,
}

def _to_epoch(value):
    if not value or not isinstance(value, str):
        return None
    text = value.strip()
    if text.endswith(("Z", "z")):
        text = text[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    try:
        return int(parsed.timestamp())
    except (OverflowError, OSError, ValueError):
        return None


def parse_event(item):
    if not isinstance(item, dict):
        return None
    coords = str(item.get("Coordinates") or "")
    parts = [p.strip() for p in coords.split(",")]
    if len(parts) != 2:
        return None
    try:
        lat = float(parts[0])
        lng = float(parts[1])
    except ValueError:
        return None
    if not valid_latlng(lat, lng):
        return None
    stamp = item.get("DateTime")
    ts = _to_epoch(stamp)
    if ts is None:
        return None
    props = {}
    for key, name in (("Potensi", "potential"), ("Dirasakan", "felt"), ("Shakemap", "shakemap")):
        if item.get(key):
            props[name] = item[key]
    return {
        "source_id": "%s|%s" % (stamp, coords),
        "start_ts": ts,
        "lat": lat,
        "lng": lng,
        "start_date": datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%d"),
        "magnitude": leading_float(item.get("Magnitude")),
        "depth_km": leading_float(item.get("Kedalaman")),
        "region": item.get("Wilayah"),
        "props": props,
    }


def parse_feed(data):
    info = data.get("Infogempa") if isinstance(data, dict) else None
    node = info.get("gempa") if isinstance(info, dict) else None
    if node is None:
        return []
    items = node if isinstance(node, list) else [node]
    out = []
    for item in items:
        parsed = parse_event(item)
        if parsed:
            out.append(parsed)
    return out


def collect(client, store, bbox, limits):
    base = limits.get("base_url") or DEFAULT_BASE
    area = expand_bbox(bbox, limits["buffer_deg"])
    seen = 0
    kept = 0
    for name, suffix in FEEDS:
        data = client.fetch(base + suffix, source=SOURCE, ttl=60, min_interval=META["min_interval"]).json()
        with store.transaction():
            for event in parse_feed(data):
                seen += 1
                if not in_bbox(event["lat"], event["lng"], area):
                    continue
                props = dict(event["props"])
                props["in_feed_" + name] = True
                store.upsert_event(
                    SOURCE,
                    event["source_id"],
                    "earthquake",
                    start_ts=event["start_ts"],
                    lat=event["lat"],
                    lng=event["lng"],
                    magnitude=event["magnitude"],
                    depth_km=event["depth_km"],
                    region=event["region"],
                    props=props,
                    license=LICENSE,
                    merge_props=True,
                    start_date=event["start_date"],
                    ts_precision="second",
                    mag_type="unspecified",
                )
                kept += 1
    return {"events": kept, "seen_outside_filter": seen - kept}
