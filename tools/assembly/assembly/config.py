import copy
import math

ATTRIBUTION = "(c) OpenStreetMap contributors, ODbL 1.0, https://www.openstreetmap.org/copyright"
LICENCE = "ODbL 1.0"
DERIVED_NOTICE = "Derived database of OpenStreetMap data, licensed under ODbL 1.0. Share-alike applies to the derived database; produced works need attribution."
SRTM_NOTE = "Elevation: SRTM 1 arc-second (public domain, NASA/USGS), acquired in February 2000, before the 2010 Merapi eruption, so 2010 valley fills and channel changes are not in the elevation or slope values."
FACTS_NOTE = "Hazard parameters follow published Merapi facts listed in merapi_facts.json, each with a source URL."

REGION_SLUG = "magelang-sleman"
BBOX = (110.15, -7.85, 110.6, -7.35)
VOLCANO_SANITY = {"lat": -7.5407, "lng": 110.4457, "tolerance_m": 3000.0, "basis": "assumption: well-known Merapi summit position, used only to verify the OSM volcano node"}
VOLCANO_NAME_TOKEN = "merapi"
DEM_TILE = "S08E110"
DEM_URL_SUFFIX = "/skadi/S08/S08E110.hgt.gz"

PARAMS = {
    "pbf_margin_deg": (0.05, "assumption"),
    "summit_exclusion_m": (10000.0, "sourced:z1,z4"),
    "summit_exclusion_sector_m": (15000.0, "sourced:z4"),
    "summit_exclusion_sector_deg": ((135.0, 315.0), "assumption"),
    "summit_peak_m": (20000.0, "sourced:z3"),
    "summit_peak_sector_deg": ((157.5, 247.5), "assumption"),
    "summit_margin_score_points": (((0.0, 0.3), (5000.0, 0.6), (10000.0, 0.85), (20000.0, 1.0)), "assumption"),
    "pdc_reach_default_m": (8000.0, "sourced:e3,e6"),
    "pdc_reach_by_river_m": ({"gendol": 16000.0, "kuning": 8000.0}, "sourced:r1,r2,e6"),
    "pdc_corridor_buffer_m": (700.0, "sourced:r1"),
    "lahar_any_channel_reach_m": (16000.0, "sourced:r1"),
    "lahar_river_buffer_hard_m": (100.0, "assumption"),
    "lahar_river_buffer_soft_m": (500.0, "assumption"),
    "river_buffer_hard_m": (25.0, "assumption"),
    "river_buffer_soft_m": (150.0, "assumption"),
    "river_search_m": (1500.0, "assumption"),
    "low_lying_height_m": (5.0, "assumption"),
    "low_lying_distance_m": (300.0, "assumption"),
    "slope_smooth_cells": (2, "assumption"),
    "slope_reject_deg": (15.0, "assumption"),
    "slope_soft_start_deg": (2.0, "assumption"),
    "slope_warn_deg": (8.0, "assumption"),
    "area_min_m2": (1000.0, "assumption"),
    "area_full_score_m2": (15000.0, "assumption"),
    "area_max_m2": (250000.0, "assumption"),
    "footprint_min_m2": (150.0, "assumption"),
    "footprint_full_score_m2": (1500.0, "assumption"),
    "footprint_score_factor": (0.7, "assumption"),
    "area_unknown_score": (0.25, "assumption"),
    "slope_unknown_score": (0.3, "assumption"),
    "road_max_m": (1000.0, "assumption"),
    "road_full_score_m": (50.0, "assumption"),
    "road_warn_m": (400.0, "assumption"),
    "road_search_m": (1500.0, "assumption"),
    "tall_levels_min": (3, "assumption"),
    "tall_search_m": (100.0, "assumption"),
    "tall_warn_m": (30.0, "assumption"),
    "tall_zero_score_m": (10.0, "assumption"),
    "tall_full_score_m": (40.0, "assumption"),
    "hospital_search_m": (20000.0, "assumption"),
    "demand_radius_m": (500.0, "assumption"),
    "demand_cell_m": (250.0, "assumption"),
    "demand_min_buildings": (5, "assumption"),
    "demand_full_score_buildings": (200, "assumption"),
    "min_score": (0.45, "assumption"),
    "min_spacing_m": (1000.0, "assumption"),
    "min_new_buildings": (50, "assumption"),
    "coverage_radius_m": (1000.0, "assumption"),
    "m2_per_person": (3.5, "sourced:f1"),
    "usable_fraction_open": (0.5, "assumption"),
    "usable_fraction_covered": (0.8, "assumption"),
    "capacity_cap": (10000, "assumption"),
    "name_place_search_m": (3000.0, "assumption"),
    "name_feature_search_m": (1000.0, "assumption"),
    "weights": (
        {
            "kind": 0.20,
            "area": 0.20,
            "river": 0.14,
            "slope": 0.08,
            "summit": 0.14,
            "access": 0.08,
            "tall": 0.04,
            "demand": 0.12,
        },
        "assumption",
    ),
}

KIND_TABLE = {
    "assembly_point": {"suit": 1.0, "min_ground": None, "min_footprint": None, "label": "Titik kumpul"},
    "stadium": {"suit": 0.95, "min_ground": None, "min_footprint": None, "label": "Stadion"},
    "pitch": {"suit": 0.9, "min_ground": None, "min_footprint": None, "label": "Lapangan"},
    "village_green": {"suit": 0.85, "min_ground": None, "min_footprint": None, "label": "Lapangan desa"},
    "recreation_ground": {"suit": 0.8, "min_ground": None, "min_footprint": None, "label": "Lapangan"},
    "sports_centre": {"suit": 0.8, "min_ground": None, "min_footprint": None, "label": "Lapangan olahraga"},
    "park": {"suit": 0.8, "min_ground": None, "min_footprint": None, "label": "Taman"},
    "camp_site": {"suit": 0.7, "min_ground": None, "min_footprint": None, "label": "Area perkemahan"},
    "community_centre": {"suit": 0.65, "min_ground": None, "min_footprint": None, "label": "Balai warga"},
    "townhall": {"suit": 0.65, "min_ground": None, "min_footprint": None, "label": "Balai desa"},
    "kindergarten": {"suit": 0.4, "min_ground": 1000.0, "min_footprint": 300.0, "label": "Halaman taman kanak-kanak"},
    "school": {"suit": 0.6, "min_ground": None, "min_footprint": None, "label": "Halaman sekolah"},
    "playground": {"suit": 0.55, "min_ground": None, "min_footprint": None, "label": "Taman bermain"},
    "grass": {"suit": 0.5, "min_ground": None, "min_footprint": None, "label": "Lahan rumput"},
    "government_office": {"suit": 0.45, "min_ground": 1500.0, "min_footprint": 300.0, "label": "Halaman kantor"},
    "public_building": {"suit": 0.4, "min_ground": 1500.0, "min_footprint": 300.0, "label": "Halaman gedung umum"},
    "place_of_worship": {"suit": 0.35, "min_ground": 1500.0, "min_footprint": 300.0, "label": "Halaman tempat ibadah"},
    "shelter": {"suit": 0.3, "min_ground": 1500.0, "min_footprint": 300.0, "label": "Bangunan penampung"},
}

DB_CANDIDATE_KINDS = frozenset(
    {
        "assembly_point", "shelter", "community_centre", "townhall", "government_office", "public_building",
        "stadium", "sports_centre", "school", "place_of_worship", "camp_site", "pitch", "park",
    }
)

EXTRA_RULES = (
    ("playground", "leisure", frozenset({"playground"})),
    ("recreation_ground", "landuse", frozenset({"recreation_ground"})),
    ("village_green", "landuse", frozenset({"village_green"})),
    ("grass", "landuse", frozenset({"grass"})),
)

CAPACITY_TAG_NON_SHELTER_KINDS = frozenset({"school", "kindergarten", "place_of_worship"})

POSITIVE_PARAMS = frozenset(
    {
        "min_spacing_m", "coverage_radius_m", "demand_cell_m", "demand_radius_m", "m2_per_person", "capacity_cap",
        "river_search_m", "road_search_m", "road_max_m", "area_min_m2", "area_full_score_m2", "area_max_m2",
        "slope_smooth_cells", "summit_exclusion_m", "summit_exclusion_sector_m", "summit_peak_m",
    }
)

UNIT_INTERVAL_PARAMS = frozenset({"min_score", "usable_fraction_open", "usable_fraction_covered"})

DB_INFO_KINDS = {"hospital": "hospital", "clinic": "clinic"}

ROAD_CLASSES = frozenset(
    {
        "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified", "residential", "living_street",
        "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link",
    }
)

WATERWAY_CLASSES = frozenset({"river", "stream", "canal"})
CHANNEL_WATERWAY_CLASSES = frozenset({"river", "stream"})

LAHAR_RIVER_TOKENS = (
    "gendol", "kuning", "boyong", "krasak", "bedog", "code", "opak", "pabelan", "blongkeng", "senowo",
    "putih", "lamat", "apu", "woro", "bebeng", "trising",
)

PLACE_PREFIX = {"village": "Desa", "hamlet": "Dusun"}
NAMED_PLACE_TYPES = frozenset({"village", "hamlet", "suburb", "neighbourhood", "town", "locality", "quarter"})

INTEREST_KEYS = frozenset(
    {
        "emergency", "amenity", "office", "building", "leisure", "tourism", "natural", "highway", "waterway",
        "landuse", "place",
    }
)

FACILITY_TAGS = (
    ("toilets", "toilet"),
    ("drinking_water", "water"),
    ("wheelchair", "accessible"),
    ("electricity", "power"),
)

LIMITATIONS = (
    "Earthquake: no zone data is used, so no earthquake safety is claimed; the score only prefers open ground away from buildings with 3+ levels.",
    "Tsunami: out of scope for this bbox (inland, volcanic region).",
    "Lahar, flood and landslide are proxies from OSM waterways, SRTM slope and SRTM relief, not hazard maps. Within the lahar reach of the summit every OSM river and stream counts as a lahar channel, named or not.",
    "SRTM was acquired in February 2000, before the 2010 eruption; slope is smoothed over several 30 m cells and still has a vertical error of about 10 m.",
    "OSM multipolygon relations are not read, so areas of large parks or campuses mapped only as relations are missing.",
    "Capacity is derived from area. An OSM capacity tag is used only when it is plausible for the area and the feature is not a school or place of worship (where the tag usually counts pupils or worshippers); it is never verified.",
    "The 10 km exclusion (15 km on the south and west flank) follows the Awas level of the 2010 eruption (z1, z4). Siaga-level hazard sectors are smaller and are covered by it. Points between 15 and 20 km on the south-southwest flank were inside the peak 2010 zone (z3) and carry hazard_zone awas_peak_2010_sector.",
    "Nothing here is an official designation; every point has verified=false.",
)


class Params:
    def __init__(self, overrides=None):
        self._values = {k: copy.deepcopy(v[0]) for k, v in PARAMS.items()}
        self._basis = {k: v[1] for k, v in PARAMS.items()}
        for key, value in (overrides or {}).items():
            if key not in self._values:
                raise KeyError("unknown parameter %s" % key)
            _validate_override(key, value)
            self._values[key] = value
            self._basis[key] = "override"
        total = sum(self._values["weights"].values())
        if abs(total - 1.0) > 1e-9:
            raise ValueError("weights must sum to 1, got %s" % total)

    def __getitem__(self, key):
        return self._values[key]

    def describe(self):
        return {k: {"value": _jsonable(self._values[k]), "basis": self._basis[k]} for k in sorted(self._values)}


def _validate_override(key, value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return
    if not math.isfinite(value):
        raise ValueError("parameter %s must be finite, got %s" % (key, value))
    if key in POSITIVE_PARAMS and value <= 0:
        raise ValueError("parameter %s must be greater than 0, got %s" % (key, value))
    if key in UNIT_INTERVAL_PARAMS and not 0.0 <= value <= 1.0:
        raise ValueError("parameter %s must be between 0 and 1, got %s" % (key, value))
    if value < 0:
        raise ValueError("parameter %s must not be negative, got %s" % (key, value))


def _jsonable(value):
    if isinstance(value, tuple):
        return [_jsonable(v) for v in value]
    if isinstance(value, list):
        return [_jsonable(v) for v in value]
    if isinstance(value, dict):
        return {str(k): _jsonable(v) for k, v in sorted(value.items(), key=lambda kv: str(kv[0]))}
    return value
