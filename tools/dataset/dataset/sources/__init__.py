import importlib

from ..errors import RestrictedSource

NAMES = ("osm", "sleman", "diy", "usgs", "bmkg", "gvp", "elevation")

DEFAULT_LIMITS = {
    "buffer_deg": 2.0,
    "max_places": 50000,
    "max_road_cells": 10000,
    "max_features": 5000,
    "max_events": 20000,
    "cell_deg": 0.05,
    "osm_margin_deg": 0.05,
    "usgs_page_size": 2000,
    "usgs_min_magnitude": 2.5,
    "usgs_start_year": 1900,
    "diy_page_size": 1000,
    "diy_max_pages": 20,
    "gvp_volcano_number": 263250,
}

BLOCKED = (
    ("overpass-api.de", "robots.txt Disallow /api/ and usage policy discourages applications. Not queried."),
    ("overpass.private.coffee", "backend returned runtime errors during research. Not used."),
    ("Overpass instances needing keys", "need paid or signed-up API keys. Not used."),
    ("api.open-meteo.com", "robots.txt Disallow /. Not used. Elevation must come from a DEM file."),
    ("dataonline.bmkg.go.id", "historical earthquake download needs registration and login. Not used."),
    ("www.bmkg.go.id/api", "robots.txt Disallow /api. Not used."),
    ("BMKG catalogue PDFs (49 MB and 11 MB)", "large download needs explicit user approval, table extraction unverified."),
    ("magma.esdm.go.id", "robots.txt Disallow /. Blocked (KRB, alert levels, VONA)."),
    ("vsi.esdm.go.id", "robots.txt Disallow /. Blocked."),
    ("geoportal.esdm.go.id", "robots.txt Disallow /. Blocked (KRB layers)."),
    ("volcano.si.edu website", "Cloudflare challenge and ai-train=no signal. Only the WFS host is used and gated."),
    ("gis.bnpb.go.id, dibi.bnpb.go.id, data.bnpb.go.id", "robots Content-Signal ai-train=no. Needs written BNPB permission."),
    ("data.boyolali.go.id, geoportal.boyolali.go.id", "robots Content-Signal ai-train=no. Ask BPBD Boyolali directly."),
    ("data.jatengprov.go.id", "TLS certificate revoked. Not bypassed."),
    ("tanahair.indonesia.go.id", "HTTP 403 for our User-Agent. Not bypassed."),
    ("geoportal.magelangkab.go.id", "no shelter or hazard layers published."),
    ("satudata.klaten.go.id XLSX", "event XLSX needs a user-approved download and Crawl-Delay 10 s. Not fetched."),
    ("data.slemankab.go.id CKAN", "aggregate statistics only, /api/ disallowed. Not used."),
    ("data.go.id", "aggregate counts only, no coordinates. Not used."),
)


BLOCKED_HOSTS = (
    "overpass-api.de",
    "overpass.private.coffee",
    "api.open-meteo.com",
    "dataonline.bmkg.go.id",
    "magma.esdm.go.id",
    "vsi.esdm.go.id",
    "geoportal.esdm.go.id",
    "volcano.si.edu",
    "gis.bnpb.go.id",
    "dibi.bnpb.go.id",
    "data.bnpb.go.id",
    "data.boyolali.go.id",
    "geoportal.boyolali.go.id",
    "data.jatengprov.go.id",
    "tanahair.indonesia.go.id",
    "geoportal.magelangkab.go.id",
    "satudata.klaten.go.id",
    "data.slemankab.go.id",
    "data.go.id",
)

LINKED_EVENT_SOURCES = ("usgs", "bmkg", "diy")


def load(name):
    return importlib.import_module("dataset.sources." + name)


def source_limits(name, limits):
    merged = dict(DEFAULT_LIMITS)
    merged.update(limits or {})
    base = (limits or {}).get("base_urls", {}).get(name)
    merged["base_url"] = base
    return merged


def run(name, client, store, bbox, limits=None):
    module = load(name)
    merged = source_limits(name, limits)
    if module.META.get("restricted") and not merged.get("allow_restricted"):
        raise RestrictedSource("%s is restricted: %s" % (name, module.META["terms_note"]))
    dry = getattr(client, "dry_run", False)
    if not dry:
        store.register_source(module.META)
    result = module.collect(client, store, bbox, merged)
    if not dry:
        if name in LINKED_EVENT_SOURCES:
            store.link_event_groups()
        store.finish_source(name)
    return result
