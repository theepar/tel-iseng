import argparse
import logging
import os
import sys

from . import sources
from .errors import (
    CircuitOpen,
    ClientError,
    DryRunSkip,
    PolicyRefused,
    RequestCapReached,
    RestrictedSource,
    RobotsDisallowed,
    SourceLimitExceeded,
    SourceNotConfigured,
)
from .http import DEFAULT_MIN_INTERVAL, PoliteClient
from .store import EXPORT_TABLES, Store, default_db_path
from .util import parse_bbox

REGIONS = {"magelang-sleman": (110.15, -7.85, 110.6, -7.35)}

EXIT_OK = 0
EXIT_ERROR = 1
EXIT_USAGE = 2
EXIT_REFUSED = 3
EXIT_CAP = 4
EXIT_CIRCUIT = 5
EXIT_NOT_CONFIGURED = 6

log = logging.getLogger("dataset")


def build_parser():
    parser = argparse.ArgumentParser(prog="python -m dataset", description="Tel-Iseng shelter dataset collector")
    parser.add_argument("--db", help="SQLite file (default data/dataset.db or DATASET_DB)")
    parser.add_argument("-v", "--verbose", action="store_true")
    sub = parser.add_subparsers(dest="command", required=True)

    collect = sub.add_parser("collect", help="collect one source or all")
    collect.add_argument("source", choices=("all",) + sources.NAMES)
    collect.add_argument("--max-requests", type=int, default=200)
    collect.add_argument("--dry-run", action="store_true")
    collect.add_argument("--region", choices=sorted(REGIONS), default="magelang-sleman")
    collect.add_argument("--bbox", help="lon_min,lat_min,lon_max,lat_max (overrides --region)")
    collect.add_argument("--osm-pbf", default=os.environ.get("DATASET_OSM_PBF"))
    collect.add_argument("--min-interval", type=float, default=DEFAULT_MIN_INTERVAL)
    collect.add_argument("--refresh", action="store_true", help="revalidate cached responses with conditional GET")
    collect.add_argument("--allow-restricted", action="store_true")
    collect.add_argument("--offline", action="store_true", help="parse cached responses only, never touch the network")
    collect.add_argument("--allow-host", action="append", default=[], metavar="HOST", help="override the blocked host list for HOST")
    collect.add_argument("--buffer-deg", type=float)
    collect.add_argument("--base-url", action="append", default=[], metavar="SOURCE=URL")

    sub.add_parser("stats", help="row counts, last run, licences")

    export = sub.add_parser("export-csv", help="export a table as CSV")
    export.add_argument("table", choices=EXPORT_TABLES)
    export.add_argument("--out")

    sub.add_parser("check-terms", help="print licences and attribution to show in the app")
    return parser


def default_client_factory(store, args):
    return PoliteClient(
        store,
        min_interval=max(DEFAULT_MIN_INTERVAL, args.min_interval),
        max_requests=args.max_requests,
        dry_run=args.dry_run,
        ttl_override=0 if args.refresh else None,
        allow_hosts=args.allow_host,
        offline=args.offline,
    )


def parse_base_urls(items):
    out = {}
    for item in items:
        name, _, url = item.partition("=")
        if name not in sources.NAMES or not url:
            raise ValueError("bad --base-url %r" % item)
        out[name] = url
    return out


def exit_code_for(error):
    if isinstance(error, (RobotsDisallowed, PolicyRefused, RestrictedSource)):
        return EXIT_REFUSED
    if isinstance(error, RequestCapReached):
        return EXIT_CAP
    if isinstance(error, CircuitOpen):
        return EXIT_CIRCUIT
    if isinstance(error, SourceNotConfigured):
        return EXIT_NOT_CONFIGURED
    return EXIT_ERROR


def cmd_collect(args, client_factory, out):
    try:
        bbox = parse_bbox(args.bbox) if args.bbox else REGIONS[args.region]
        base_urls = parse_base_urls(args.base_url)
    except ValueError as err:
        print("error: %s" % err, file=sys.stderr)
        return EXIT_USAGE
    if args.max_requests < 1:
        print("error: --max-requests must be at least 1", file=sys.stderr)
        return EXIT_USAGE
    limits = {"osm_pbf": args.osm_pbf, "allow_restricted": args.allow_restricted, "base_urls": base_urls}
    if args.buffer_deg is not None:
        limits["buffer_deg"] = args.buffer_deg
    db_path = args.db or default_db_path()
    if args.dry_run and db_path != ":memory:" and not os.path.exists(db_path):
        db_path = ":memory:"
    store = Store(db_path)
    client = client_factory(store, args)
    explicit = args.source != "all"
    names = list(sources.NAMES) if not explicit else [args.source]
    worst = EXIT_OK
    for name in names:
        module = sources.load(name)
        if not explicit and module.META.get("restricted") and not args.allow_restricted:
            print("%s: skipped (restricted, needs --allow-restricted)" % name, file=out)
            continue
        if not explicit and name == "osm" and not args.osm_pbf:
            print("osm: skipped (no --osm-pbf)", file=out)
            continue
        planned_before = len(client.planned)
        try:
            result = sources.run(name, client, store, bbox, limits)
            print("%s: ok %s" % (name, result), file=out)
        except DryRunSkip:
            for url, how in client.planned[planned_before:]:
                print("%s: would fetch %s [%s]" % (name, url, how), file=out)
        except (ClientError, SourceNotConfigured, RestrictedSource, SourceLimitExceeded) as err:
            code = exit_code_for(err)
            print("%s: %s: %s" % (name, type(err).__name__, err), file=sys.stderr)
            worst = max(worst, code)
            if isinstance(err, RequestCapReached):
                break
        except Exception as err:
            log.exception("%s failed", name)
            print("%s: failed: %s" % (name, err), file=sys.stderr)
            worst = max(worst, EXIT_ERROR)
    for entry in getattr(client, "redirect_log", []):
        print("redirect %s: %s -> %s" % (entry[2] if len(entry) > 2 else "followed", entry[0], entry[1]), file=sys.stderr)
    print("requests made: %d" % client.requests_made, file=out)
    store.close()
    return worst


def cmd_stats(args, out):
    store = Store(args.db)
    print("database: %s (schema %d, journal %s)" % (store.path, store.schema_version(), store.journal_mode()), file=out)
    for table in ("places", "hazard_zones", "events", "road_cells"):
        total = store.count(table)
        print("%s: %d rows" % (table, total), file=out)
        if table == "road_cells":
            for source, count in store.counts_by_source(table).items():
                print("  %-8s %d" % (source, count), file=out)
            continue
        for source, kind, count in store.kinds_by_source(table):
            print("  %-8s %-22s %d" % (source, kind, count), file=out)
    print("raw_fetch: %d cached responses" % store.count("raw_fetch"), file=out)
    print("sources:", file=out)
    for row in store.source_rows():
        print("  %-8s last_run=%s rows=%d licence=%s" % (row["source"], row["last_run"] or "never", row["rows"], row["license"]), file=out)
    store.close()
    return EXIT_OK


def cmd_export(args, out):
    store = Store(args.db)
    if args.out:
        with open(args.out, "w", encoding="utf-8", newline="") as handle:
            count = store.export_csv(args.table, handle)
        print("wrote %d rows to %s" % (count, args.out), file=out)
    else:
        store.export_csv(args.table, out)
    store.close()
    return EXIT_OK


def cmd_check_terms(args, out):
    for name in sources.NAMES:
        meta = sources.load(name).META
        print("[%s] %s" % (name, meta["title"]), file=out)
        print("  licence:     %s" % meta["license"], file=out)
        print("  attribution: %s" % meta["attribution"], file=out)
        print("  terms:       %s" % meta["terms_note"], file=out)
        print("  restricted:  %s" % ("yes, needs --allow-restricted" if meta.get("restricted") else "no"), file=out)
    print("", file=out)
    print("Blocked or skipped sources:", file=out)
    for name, reason in sources.BLOCKED:
        print("  - %s: %s" % (name, reason), file=out)
    return EXIT_OK


def main(argv=None, client_factory=None, out=None):
    out = out or sys.stdout
    try:
        args = build_parser().parse_args(argv)
    except SystemExit as err:
        return EXIT_USAGE if err.code not in (0, None) else EXIT_OK
    logging.basicConfig(level=logging.INFO if args.verbose else logging.WARNING, format="%(levelname)s %(name)s: %(message)s")
    if args.command == "collect":
        return cmd_collect(args, client_factory or default_client_factory, out)
    if args.command == "stats":
        return cmd_stats(args, out)
    if args.command == "export-csv":
        return cmd_export(args, out)
    return cmd_check_terms(args, out)
