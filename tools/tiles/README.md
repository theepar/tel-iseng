# tools/tiles — offline raster map tiles

Builds per-region raster `.mbtiles` (PNG, z10-16) and the bundled low-zoom Indonesia basemap (z0-8) for the
mobile client (any map library that reads MBTiles). Low RAM target: raster tiles, not vector.

## Rules

- **Never bulk-download from `tile.openstreetmap.org`** (or any OSM-operated tile server). The OSM tile usage
  policy forbids it. Tiles are rendered from **our own OSM extract** with a **local** renderer.
- `render_tiles.py` enforces this: it only talks to `localhost`, `127.0.0.1`, `::1`, refuses every other host
  (explicitly `openstreetmap.org`), ignores proxy env vars and refuses redirects.
- Attribution **"© OpenStreetMap contributors"** is written into the MBTiles metadata and must be visible on the map
  in the app (map attribution widget and About/credits screen). OSM data is ODbL.
- Python parts use the standard library only (Python 3.10+; tested on 3.14). Run with `-I`.
  Nothing here downloads anything; the download/install steps below are manual admin steps.

## Files

| File | Purpose |
|---|---|
| `regions.json` | bbox / zoom range / size-estimate constants per region slug (`magelang-sleman`, `indonesia-basemap`) |
| `tile_math.py` | lat/lng <-> tile, tile count per zoom, size estimate (`avg_tile_kb`, default 15) |
| `render_tiles.py` | fetch z/x/y.png from a local tile server (resumable, polite), then package + verify |
| `build_mbtiles.py` | `z/x/y.png` dir -> MBTiles 1.3 (TMS rows, metadata, unique index), `--verify` |
| `tests/` | `python -I -m unittest discover -s tools/tiles/tests` |

Working output goes to `tools/tiles/work/<slug>/tiles/` and `tools/tiles/out/<slug>.mbtiles` (git-ignored).

## 0. Check size before rendering

```
python -I tools/tiles/tile_math.py --region magelang-sleman
python -I tools/tiles/tile_math.py --bbox 110.2 -7.82 110.52 -7.42 --min-zoom 10 --max-zoom 16 --avg-kb 12
```

z16 is ~75% of the size. The Go backend has no upload limit, but phones download the file on weak signal, so keep a
region under ~100 MB. If the estimate exceeds it, shrink the bbox or drop to max_zoom 15. The default 15 KB/tile is a guess;
after the first render use the real average (`size / tiles`) as `avg_tile_kb` in `regions.json`.

## 1. Get an OSM extract (manual, once)

Geofabrik (OSM data, not tiles; fine to download once):

- Java island: `https://download.geofabrik.de/asia/indonesia/java-latest.osm.pbf` (region packs)
- Whole Indonesia: `https://download.geofabrik.de/asia/indonesia-latest.osm.pbf` (basemap)

Alternative: Protomaps planet/regional extract (`pmtiles extract`) if your renderer supports PMTiles.
Record the extract date; it goes into the tileset `description`/version.

## 2. Clip to the region bbox

`bbox` is `minLng,minLat,maxLng,maxLat` as in `regions.json`.

```
osmium extract -b 110.20,-7.82,110.52,-7.42 -s smart -o work/magelang-sleman.osm.pbf java-latest.osm.pbf
# or with GDAL:  ogr2ogr -f GPKG -spat 110.20 -7.82 110.52 -7.42 ...
```

## 3. Build vector tiles and run a local renderer

The tile server renders raster PNG from **vector** tiles + a style, so convert the extract first.

1. Vector tiles (OpenMapTiles schema) with Planetiler (needs Java 21+; first run also fetches its own
   auxiliary data such as water polygons/Natural Earth, which is expected):
   ```
   java -Xmx2g -jar planetiler.jar --osm-path=work/magelang-sleman.osm.pbf --output=work/magelang-sleman.vector.mbtiles --download
   ```
2. Run `tileserver-gl` (the full one, not `-light`, which cannot render raster) bound to localhost:
   ```
   docker run --rm -p 127.0.0.1:8080:8080 -v "$PWD/work/ts:/data" maptiler/tileserver-gl
   ```
   `work/ts/config.json` points `data` at the `.vector.mbtiles` and `styles` at an OpenMapTiles-compatible OSM style
   (e.g. OSM Bright / OSM Liberty). Make the style fully local: sprites, fonts (glyphs) and sources must be served
   from `/data`, no remote URLs, otherwise rendering silently depends on the internet.
3. Sanity check in a browser: `http://127.0.0.1:8080/styles/osm-bright/#12/-7.60/110.36`. Pick a style whose
   roads/labels stay legible when the app overlays shelters and routes; keep colours light and the PNG small.

Raster URL pattern (default in `render_tiles.py`): `{server}/styles/{style}/{z}/{x}/{y}.png`
(256 px tiles). Change with `--url-template` for another local renderer (still localhost only).

## 4. Render and package

```
python -I tools/tiles/render_tiles.py magelang-sleman --server http://127.0.0.1:8080 --style osm-bright
```

- Prints the estimate, probes the server once, then fetches every tile with 4 concurrent requests
  (`--workers`, max 16; `--delay` to throttle). Re-run the same command to resume; valid existing tiles are skipped.
- Any failed tile aborts packaging (exit 1) unless `--allow-missing`.
- Then packages `out/<slug>.mbtiles` (use `--force` to overwrite) and verifies it.
- `--dry-run` = estimate only. `--no-build` = fetch only.

Package/verify separately:

```
python -I tools/tiles/build_mbtiles.py tools/tiles/work/magelang-sleman/tiles -o out.mbtiles \
    --name "Magelang + Sleman" --bbox 110.20 -7.82 110.52 -7.42 --verify
python -I tools/tiles/build_mbtiles.py -o out.mbtiles --verify      # verify an existing file
```

MBTiles 1.3 details: tables `metadata`, `tiles`; unique index `tile_index`; `tile_row` is TMS
(`2^z - 1 - y`); metadata `name, format=png, bounds, center, minzoom, maxzoom, attribution, type=baselayer, version`.
The Flutter MBTiles provider must flip the row back (`y = 2^z - 1 - tile_row`) when reading.

## 5. Check size and publish

1. `ls -l out/<slug>.mbtiles` - keep it under ~100 MB. To shrink: smaller bbox, max_zoom 15,
   or optional external PNG quantisation (e.g. `pngquant`) on the tiles dir before packaging.
2. Copy it to `backend/data/tiles/<slug>.mbtiles` (on the VPS: the `data/tiles/` folder next to the server). The
   file name must match the region slug.
3. Keep `min_zoom` / `max_zoom` / `bbox` / `center` in `backend/data/regions/<slug>/region.json` consistent with
   `regions.json` here.
4. No restart or upload step is needed. The backend reads the file on each request and reports `tiles_url`,
   `tiles_size_mb` and `tiles_size_bytes` in `GET /api/regions` and the pack. `GET /tiles/<slug>.mbtiles` supports
   `Range` for resumed downloads.
5. Tiles are **not** part of `data_version` (that hash covers region data only). Phones detect a new tile file by
   a changed `tiles_size_bytes` and re-download it.

## Bundled low-zoom basemap (z0-8, Flutter assets)

Same pipeline with the `indonesia-basemap` entry (estimate ~700 tiles, a few MB at ~4 KB/tile):

```
java -Xmx4g -jar planetiler.jar --osm-path=indonesia-latest.osm.pbf --output=work/indonesia.vector.mbtiles --maxzoom=8 --download
# restart tileserver-gl on that data, then:
python -I tools/tiles/render_tiles.py indonesia-basemap --server http://127.0.0.1:8080 --style osm-bright
```

Copy `out/indonesia-basemap.mbtiles` into the Flutter app's assets (declare it in `pubspec.yaml`) and copy it to
app storage on first launch (sqlite cannot open directly from the asset bundle). Keep it under ~6 MB
(`max_size_mb` in `regions.json` triggers a warning); low zoom is mostly water so PNGs are tiny. It is an
OSM-only asset (no MAGMA/PVMBG data), so it is not covered by the NDA purge rules, but it still needs the OSM
attribution.

## Not verified here

No real extract/render was run: Geofabrik, osmium, Planetiler, tileserver-gl and the real size per tile are untested.
Tests cover tile math, MBTiles building/verification and the localhost-only guard (against a synthetic local server).

## 4. Shrink the PNGs (optional, needs Pillow)

Rendered tiles are 32-bit PNG. Reducing them to an 8-bit palette cuts the file by about half with no visible change on this style
(`magelang-sleman` z10-16, 10404 tiles: 209 MB -> 101 MB of PNG with 128 colours, 109 MB packaged):

```
python -I tools/tiles/quantize_tiles.py work/magelang-sleman/tiles work/magelang-sleman/tiles-q --colors 128
python -I tools/tiles/build_mbtiles.py work/magelang-sleman/tiles-q -o out/magelang-sleman.mbtiles --name "SIAGA Magelang + Sleman" --bbox 110.15 -7.85 110.60 -7.35 --min-zoom 10 --max-zoom 16 --center 110.375 -7.6 12 --tileset-version <yyyymmdd> --force --verify
```

## Production

The file lives outside the release on the server, in `~/.local/share/tel-iseng/tiles/magelang-sleman.mbtiles`. `scripts/deploy.ps1`
links that folder into each new release as `data/tiles`, so a deploy keeps serving the same file. To replace the map, copy the new
file over it and restart the service. Clients notice the change through `tiles_size_bytes` in the sync response.
