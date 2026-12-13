import argparse
import math
import sqlite3
from contextlib import closing
from pathlib import Path


PACKS = {
    "indonesia": (0, 9, None),
    "sumatra": (10, 14, (94.0, -6.5, 106.5, 6.7)),
    "jawa-bali": (10, 14, (104.7, -9.5, 116.1, -5.0)),
    "kalimantan": (10, 14, (108.0, -4.6, 119.7, 4.7)),
    "sulawesi": (10, 14, (117.7, -7.8, 127.7, 6.0)),
    "nusa-tenggara": (10, 14, (115.6, -11.6, 125.5, -7.4)),
    "maluku": (10, 14, (123.5, -9.2, 135.8, 3.3)),
    "papua": (10, 14, (129.0, -10.1, 141.5, 1.8)),
}


def tile_bounds(bounds, zoom):
    extent = 1 << zoom
    if bounds is None:
        return 0, extent - 1, 0, extent - 1
    west, south, east, north = bounds

    def x(longitude):
        return int((longitude + 180) / 360 * extent)

    def row(latitude):
        y = (1 - math.asinh(math.tan(math.radians(latitude))) / math.pi) / 2
        return extent - 1 - int(y * extent)

    return x(west), x(east), row(south), row(north)


def export(source, out, slug):
    low, high, bounds = PACKS[slug]
    final = out / f"vector-{slug}.mbtiles"
    partial = out / f".vector-{slug}.mbtiles.partial"
    partial.unlink(missing_ok=True)
    with closing(sqlite3.connect(partial, uri=True)) as db:
        db.execute("ATTACH DATABASE ? AS source", (source.resolve().as_uri() + "?mode=ro",))
        db.executescript("""
            CREATE TABLE metadata (name TEXT PRIMARY KEY, value TEXT);
            CREATE TABLE tiles_shallow (
                zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data_id INTEGER,
                PRIMARY KEY (zoom_level, tile_column, tile_row)
            ) WITHOUT ROWID;
            CREATE TABLE tiles_data (tile_data_id INTEGER PRIMARY KEY, tile_data BLOB);
            CREATE VIEW tiles AS
            SELECT zoom_level, tile_column, tile_row, tile_data
            FROM tiles_shallow JOIN tiles_data USING (tile_data_id);
        """)
        metadata = dict(db.execute("SELECT name, value FROM source.metadata"))
        if metadata.get("format") != "pbf" or int(metadata.get("maxzoom", -1)) < high:
            raise ValueError("Expected a Planetiler PBF archive with the required zoom range")
        metadata.update(minzoom=str(low), maxzoom=str(high))
        if bounds is not None:
            west, south, east, north = bounds
            metadata.update(
                bounds=",".join(map(str, bounds)),
                center=f"{(west + east) / 2},{(south + north) / 2},{low}",
            )
        db.executemany("INSERT INTO metadata VALUES (?, ?)", metadata.items())
        for zoom in range(low, high + 1):
            db.execute("""
                INSERT INTO tiles_shallow
                SELECT * FROM source.tiles_shallow
                WHERE zoom_level = ? AND tile_column BETWEEN ? AND ? AND tile_row BETWEEN ? AND ?
            """, (zoom, *tile_bounds(bounds, zoom)))
        db.execute("""
            INSERT INTO tiles_data
            SELECT tile_data_id, tile_data FROM source.tiles_data
            WHERE tile_data_id IN (SELECT DISTINCT tile_data_id FROM tiles_shallow)
        """)
        db.commit()
        count = db.execute("SELECT COUNT(*) FROM tiles").fetchone()[0]
        if not count or db.execute("PRAGMA quick_check").fetchone() != ("ok",):
            raise ValueError(f"Empty or unreadable pack: {slug}")
    partial.replace(final)
    print(f"{slug}: {count:,} tiles, {final.stat().st_size / (1 << 20):.1f} MiB", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Split an Indonesia Planetiler archive into offline MBTiles packs")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--pack", choices=PACKS, action="append")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for slug in args.pack or PACKS:
        export(args.source, args.output, slug)


if __name__ == "__main__":
    main()
