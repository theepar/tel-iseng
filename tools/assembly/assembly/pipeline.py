import collections
import os
import sys
import time

from . import candidates as cand_mod
from . import config, coverage, facts, features, hashing, naming, osmdb, outputs, pbfscan, rules, scoring, selection
from .geo import Projection
from .terrain import Terrain


def _log(message):
    sys.stderr.write("[assembly] %s\n" % message)
    sys.stderr.flush()


def default_paths():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    ds = os.path.join(os.path.dirname(root), "dataset", "data")
    return {
        "pbf": os.path.join(ds, "osm", "magelang-sleman.osm.pbf"),
        "osm_db": os.path.join(ds, "osm.db"),
        "dem": os.path.join(root, "data", "%s.hgt" % config.DEM_TILE),
        "facts": os.path.join(os.path.dirname(root), "ranking", "backtest", "merapi_facts.json"),
        "out": os.path.join(root, "out"),
    }


def run_pipeline(paths, overrides=None, bbox=config.BBOX, verbose=True):
    log = _log if verbose else (lambda message: None)
    params = config.Params(overrides)
    timing = collections.OrderedDict()
    t_total = time.time()

    def stage(name, t0):
        timing[name] = round(time.time() - t0, 2)
        log("%s done in %.1fs" % (name, timing[name]))

    t0 = time.time()
    _, fact_index = facts.load_facts(paths["facts"])
    cited = facts.cited_facts(fact_index, facts.facts_cited_by_params(params))
    missing = [fid for fid, row in cited.items() if not row["found"]]
    if missing:
        raise ValueError("facts file lacks cited ids: %s" % ", ".join(missing))
    db_places = osmdb.load_places(paths["osm_db"])
    terrain = Terrain.load(paths["dem"])
    summit = features.find_summit(db_places, bbox)
    proj = Projection((bbox[1] + bbox[3]) / 2.0, (bbox[0] + bbox[2]) / 2.0)
    stage("load_inputs", t0)

    t0 = time.time()
    scan = pbfscan.scan_pbf(paths["pbf"], bbox, params, proj, progress=log)
    stage("scan_pbf", t0)

    t0 = time.time()
    cands, cand_stats = cand_mod.build_candidates(db_places, scan, bbox)
    ctx = features.build_context(params, proj, terrain, scan, db_places, summit)
    stage("build_candidates", t0)

    t0 = time.time()
    reject_primary = collections.Counter()
    reject_any = collections.Counter()
    kind_total = collections.Counter(c["kind"] for c in cands)
    passed = []
    source_tag_outcomes = []
    for cand in cands:
        f = features.compute_features(ctx, cand)
        reasons = rules.reject_reasons(params, cand, f)
        if cand["source_tag"]:
            source_tag_outcomes.append({"osm_id": cand["id"], "rejected_for": sorted(reasons)})
        if reasons:
            reject_primary[rules.primary_reason(reasons)] += 1
            for code in reasons:
                reject_any[code] += 1
            continue
        score, parts = scoring.score_candidate(params, cand, f)
        item = dict(cand)
        item["features"] = f
        item["score"] = score
        item["score_parts"] = parts
        item["x"] = f["x"]
        item["y"] = f["y"]
        passed.append(item)
    stage("features_filters_scoring", t0)

    t0 = time.time()
    selected, sel_stats, dropped = selection.select(params, passed, scan.demand_cells)
    place_index = naming.build_place_index(scan)
    capacity_sources = collections.Counter()
    name_sources = collections.Counter()
    for rank, cand in enumerate(selected, start=1):
        f = cand["features"]
        cand["rank"] = rank
        name, name_source = naming.resolve_name(ctx, place_index, cand, f)
        cand["name_final"] = name
        cand["name_source"] = name_source
        capacity, capacity_source, capacity_flag = scoring.estimate_capacity(params, cand, f)
        cand["capacity"] = capacity
        cand["capacity_source"] = capacity_source
        cand["capacity_flag"] = capacity_flag
        cand["reasons"], cand["warnings"] = scoring.explain(params, cand, f, name_source, capacity_source, capacity_flag)
        capacity_sources[capacity_source or "unknown"] += 1
        name_sources[name_source] += 1
    stage("select_and_describe", t0)

    t0 = time.time()
    cov = coverage.coverage_report(params, scan, proj, selected, ctx.summit, place_index)
    cov["attribution"] = config.ATTRIBUTION
    cov["licence"] = config.LICENCE
    cov["derived_database_licence"] = config.LICENCE
    stage("coverage", t0)

    geojson = outputs.build_geojson(selected)
    pack = outputs.build_pack(selected)
    caps = sorted(c["capacity"] for c in selected if c["capacity_source"])
    run_report = {
        "tool": "assembly",
        "version": "1.0.0",
        "region": config.REGION_SLUG,
        "bbox": list(bbox),
        "attribution": config.ATTRIBUTION,
        "licence": config.LICENCE,
        "derived_database_licence": config.LICENCE,
        "notices": [config.DERIVED_NOTICE, config.SRTM_NOTE, config.FACTS_NOTE],
        "reference_data_used": False,
        "inputs": {
            "pbf": hashing.describe_file(paths["pbf"]),
            "osm_db": hashing.describe_file(paths["osm_db"]),
            "dem": hashing.describe_file(paths["dem"]),
            "facts": hashing.describe_file(paths["facts"]),
        },
        "facts_cited": cited,
        "summit": {k: summit[k] for k in ("id", "name", "lat", "lng", "elevation_m", "check_offset_m")},
        "parameters": params.describe(),
        "kind_policy": {k: v for k, v in sorted(config.KIND_TABLE.items())},
        "pbf_scan": dict(sorted(scan.counts.items())),
        "stages": {
            "osm_db_places": len(db_places),
            "candidates_total": len(cands),
            "candidates_from_osm_db": cand_stats["from_db"],
            "candidates_from_pbf_extra_kinds": cand_stats["from_pbf_extra"],
            "candidates_with_polygon_area": sum(1 for c in cands if c["area_m2"] is not None),
            "candidates_by_kind": dict(sorted(kind_total.items())),
            "rejected_hard_total": len(cands) - len(passed),
            "rejected_hard_by_primary_reason": dict(sorted(reject_primary.items())),
            "rejected_hard_by_any_reason": dict(sorted(reject_any.items())),
            "passed_hard_filters": len(passed),
            "passed_by_kind": dict(sorted(collections.Counter(c["kind"] for c in passed).items())),
            "below_min_score": sel_stats["below_min_score"],
            "suppressed_by_spacing": sel_stats["suppressed_by_spacing"],
            "no_new_coverage": sel_stats["no_new_coverage"],
            "source_tag_kept": sel_stats["source_tag_kept"],
            "selected": sel_stats["selected"],
            "selected_by_kind": dict(sorted(collections.Counter(c["kind"] for c in selected).items())),
            "selected_with_unknown_area": sum(1 for c in selected if c["features"]["area_m2"] is None),
            "selected_name_sources": dict(sorted(name_sources.items())),
            "selected_capacity_sources": dict(sorted(capacity_sources.items())),
            "selected_capacity_known_quantiles": {
                "min": caps[0] if caps else None,
                "median": caps[len(caps) // 2] if caps else None,
                "max": caps[-1] if caps else None,
            },
            "osm_assembly_point_outcomes": sorted(source_tag_outcomes, key=lambda row: row["osm_id"]),
        },
        "coverage_headline": {
            "radius_m": params["coverage_radius_m"],
            "cell_share": cov["all_cells"]["within_%dm" % int(params["coverage_radius_m"])]["cell_share"],
            "building_share": cov["all_cells"]["within_%dm" % int(params["coverage_radius_m"])]["building_share"],
        },
        "limitations": list(config.LIMITATIONS),
    }
    os.makedirs(paths["out"], exist_ok=True)
    outputs.write_text(os.path.join(paths["out"], "titik_kumpul.geojson"), outputs.dumps(geojson))
    outputs.write_text(os.path.join(paths["out"], "titik_kumpul_pack.json"), outputs.dumps(pack))
    outputs.write_text(os.path.join(paths["out"], "coverage.json"), outputs.dumps(cov))
    outputs.write_text(os.path.join(paths["out"], "run_report.json"), outputs.dumps(run_report))
    timing["total"] = round(time.time() - t_total, 2)
    outputs.write_text(os.path.join(paths["out"], "run_timing.json"), outputs.dumps({"seconds": dict(timing)}))
    return {"run_report": run_report, "coverage": cov, "geojson": geojson, "pack": pack, "timing": dict(timing), "selected": selected}
