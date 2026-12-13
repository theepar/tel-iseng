import argparse
import json
import os
import sys

from . import evaluate, pipeline, terrain


def _paths(args):
    paths = pipeline.default_paths()
    for key in ("pbf", "osm_db", "dem", "facts", "out"):
        value = getattr(args, key, None)
        if value:
            paths[key] = value
    return paths


def cmd_build(args):
    paths = _paths(args)
    overrides = {}
    if args.min_spacing is not None:
        overrides["min_spacing_m"] = float(args.min_spacing)
    if args.min_score is not None:
        overrides["min_score"] = float(args.min_score)
    result = pipeline.run_pipeline(paths, overrides, verbose=not args.quiet)
    stages = result["run_report"]["stages"]
    print("candidates: %d" % stages["candidates_total"])
    print("rejected by hard filters: %d" % stages["rejected_hard_total"])
    for code, count in sorted(stages["rejected_hard_by_primary_reason"].items(), key=lambda kv: (-kv[1], kv[0])):
        print("  %-24s %d" % (code, count))
    print("selected: %d" % stages["selected"])
    head = result["run_report"]["coverage_headline"]
    print("coverage within %d m: cells %.3f, buildings %.3f" % (head["radius_m"], head["cell_share"], head["building_share"]))
    print("runtime: %.1f s" % result["timing"]["total"])
    print("output: %s" % paths["out"])
    return 0


def cmd_report(args):
    out = args.out or pipeline.default_paths()["out"]
    report_path = os.path.join(out, "run_report.json")
    cov_path = os.path.join(out, "coverage.json")
    if not os.path.isfile(report_path) or not os.path.isfile(cov_path):
        print("no build output in %s, run build first" % out, file=sys.stderr)
        return 2
    with open(report_path, "r", encoding="utf-8") as handle:
        report = json.load(handle)
    with open(cov_path, "r", encoding="utf-8") as handle:
        cov = json.load(handle)
    stages = report["stages"]
    print(report["attribution"])
    print("derived database licence: %s" % report["derived_database_licence"])
    print("candidates: %d (polygon area known for %d)" % (stages["candidates_total"], stages["candidates_with_polygon_area"]))
    print("rejected by hard filters: %d" % stages["rejected_hard_total"])
    for code, count in sorted(stages["rejected_hard_by_primary_reason"].items(), key=lambda kv: (-kv[1], kv[0])):
        print("  %-24s %d" % (code, count))
    print("passed: %d, below min score: %d, spacing: %d, no new coverage: %d" % (stages["passed_hard_filters"], stages["below_min_score"], stages["suppressed_by_spacing"], stages["no_new_coverage"]))
    print("selected: %d" % stages["selected"])
    for kind, count in sorted(stages["selected_by_kind"].items(), key=lambda kv: (-kv[1], kv[0])):
        print("  %-20s %d" % (kind, count))
    allc = cov["all_cells"]
    print("demand cells: %d, buildings: %d" % (allc["cells"], allc["buildings"]))
    for key in sorted(k for k in allc if k.startswith("within_")):
        print("  %-14s cells %.3f buildings %.3f" % (key, allc[key]["cell_share"], allc[key]["building_share"]))
    print("uncovered clusters: %d, top:" % cov["uncovered"]["clusters_total"])
    for cluster in cov["uncovered"]["top_clusters"][:5]:
        print("  %d buildings near %s (%.1f km from summit)" % (cluster["buildings"], cluster["nearest_named_place"], cluster["summit_dist_km"]))
    return 0


def cmd_evaluate(args):
    out = args.out or pipeline.default_paths()["out"]
    result = evaluate.run_evaluate(args.reference_db, out)
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


def cmd_extract_dem(args):
    paths = pipeline.default_paths()
    source = args.source_db
    target = args.dem or paths["dem"]
    size = terrain.extract_dem(source, target)
    print("wrote %s (%d bytes)" % (target, size))
    return 0


def build_parser():
    parser = argparse.ArgumentParser(prog="assembly", description="Generate assembly points (titik kumpul) from OSM, SRTM and published Merapi facts")
    sub = parser.add_subparsers(dest="command", required=True)
    b = sub.add_parser("build", help="run the full pipeline and write outputs")
    b.add_argument("--pbf")
    b.add_argument("--osm-db", dest="osm_db")
    b.add_argument("--dem")
    b.add_argument("--facts")
    b.add_argument("--out")
    b.add_argument("--min-spacing", type=float)
    b.add_argument("--min-score", type=float)
    b.add_argument("--quiet", action="store_true")
    b.set_defaults(func=cmd_build)
    r = sub.add_parser("report", help="print a summary of the last build")
    r.add_argument("--out")
    r.set_defaults(func=cmd_report)
    e = sub.add_parser("evaluate", help="local-only comparison with an official reference set, prints aggregates")
    e.add_argument("--reference-db", dest="reference_db", required=True)
    e.add_argument("--out")
    e.set_defaults(func=cmd_evaluate)
    x = sub.add_parser("extract-dem", help="extract the cached SRTM tile from a collector database, no network")
    x.add_argument("--source-db", dest="source_db", default=os.path.join(os.path.dirname(pipeline.default_paths()["osm_db"]), "dataset.db"))
    x.add_argument("--dem")
    x.set_defaults(func=cmd_extract_dem)
    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    return args.func(args)
