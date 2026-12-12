from datetime import datetime, timezone

from ..util import valid_latlng

SOURCE = "gvp"
LICENSE = "UNVERIFIED. Smithsonian GVP, attribute Global Volcanism Program. Reserves ai-train=no on volcano.si.edu"
DEFAULT_BASE = "https://webservices.volcano.si.edu/geoserver/GVP-VOTW/wfs"

META = {
    "name": SOURCE,
    "title": "Smithsonian GVP WFS: Merapi volcano record and eruption history",
    "url": "https://volcano.si.edu/",
    "license": "UNVERIFIED (GeoServer says Fees=NONE, AccessConstraints=NONE; terms page blocked by Cloudflare)",
    "attribution": "Global Volcanism Program, Smithsonian Institution (volcano.si.edu).",
    "terms_note": (
        "RESTRICTED: volcano.si.edu robots.txt sets Content-Signal ai-train=no with an EU DSM Art. 4 rights reservation. "
        "This dataset exists to train a ranking model, so collection needs --allow-restricted and written clearance from GVP. "
        "Display or reference use with attribution is within the stated signals."
    ),
    "restricted": True,
    "min_interval": 2.0,
}


def event_ts(year, month, day):
    if year is None or year < 1 or year > 9999:
        return None
    try:
        return int(datetime(int(year), int(month or 1) or 1, int(day or 1) or 1, tzinfo=timezone.utc).timestamp())
    except (ValueError, OverflowError):
        return None


def parse_volcano(feature):
    props = feature.get("properties") or {}
    lat = props.get("Latitude")
    lng = props.get("Longitude")
    if not valid_latlng(lat, lng) or props.get("Volcano_Number") is None:
        return None
    return {
        "source_id": str(props["Volcano_Number"]),
        "name": props.get("Volcano_Name"),
        "lat": float(lat),
        "lng": float(lng),
        "elevation_m": props.get("Elevation"),
        "tags": {
            "primary_volcano_type": props.get("Primary_Volcano_Type"),
            "last_eruption_year": props.get("Last_Eruption_Year"),
            "volcano_number": props.get("Volcano_Number"),
        },
    }


def parse_eruption(feature, volcano):
    props = feature.get("properties") or {}
    if props.get("Eruption_Number") is None:
        return None
    start_year = props.get("StartDateYear")
    end_year = props.get("EndDateYear")
    detail = {
        "vei": props.get("ExplosivityIndexMax"),
        "vei_modifier": props.get("ExplosivityIndexModifier"),
        "activity_type": props.get("Activity_Type"),
        "activity_area": props.get("ActivityArea"),
        "activity_unit": props.get("ActivityUnit"),
        "start_evidence_method": props.get("StartEvidenceMethod"),
        "start_year": start_year,
        "start_month": props.get("StartDateMonth"),
        "start_day": props.get("StartDateDay"),
        "start_uncertainty": props.get("StartDateUncertainty"),
        "end_year": end_year,
        "end_month": props.get("EndDateMonth"),
        "end_day": props.get("EndDateDay"),
        "volcano_number": props.get("Volcano_Number"),
    }
    return {
        "source_id": str(props["Eruption_Number"]),
        "start_ts": event_ts(start_year, props.get("StartDateMonth"), props.get("StartDateDay")),
        "end_ts": event_ts(end_year, props.get("EndDateMonth"), props.get("EndDateDay")),
        "lat": volcano["lat"] if volcano else None,
        "lng": volcano["lng"] if volcano else None,
        "region": volcano["name"] if volcano else None,
        "props": detail,
    }


def _wfs(client, base, typename, number):
    return client.fetch(
        base,
        {
            "service": "WFS",
            "version": "1.0.0",
            "request": "GetFeature",
            "outputFormat": "application/json",
            "typeName": typename,
            "CQL_FILTER": "Volcano_Number=%d" % number,
        },
        source=SOURCE,
        min_interval=META["min_interval"],
    ).json()


def collect(client, store, bbox, limits):
    base = limits.get("base_url") or DEFAULT_BASE
    number = int(limits["gvp_volcano_number"])
    volcano = None
    volcano_data = _wfs(client, base, "GVP-VOTW:Smithsonian_VOTW_Holocene_Volcanoes", number)
    for feature in volcano_data.get("features") or []:
        volcano = parse_volcano(feature)
        break
    eruption_data = _wfs(client, base, "GVP-VOTW:Smithsonian_VOTW_Holocene_Eruptions", number)
    stored = 0
    with store.transaction():
        if volcano:
            store.upsert_place(
                SOURCE,
                volcano["source_id"],
                "volcano",
                volcano["name"],
                volcano["lat"],
                volcano["lng"],
                elevation_m=volcano["elevation_m"],
                tags=volcano["tags"],
                license=LICENSE,
            )
        for feature in eruption_data.get("features") or []:
            event = parse_eruption(feature, volcano)
            if event is None:
                continue
            store.upsert_event(
                SOURCE,
                event["source_id"],
                "volcanic_eruption",
                start_ts=event["start_ts"],
                end_ts=event["end_ts"],
                lat=event["lat"],
                lng=event["lng"],
                region=event["region"],
                props=event["props"],
                license=LICENSE,
            )
            stored += 1
    return {"events": stored, "volcano": 1 if volcano else 0}
