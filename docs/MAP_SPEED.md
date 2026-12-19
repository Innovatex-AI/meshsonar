# App map speed (Dec 19 2026, build 125)

Andy, 2026-12-19: tiles took many seconds to load in the app and on the web, on every map in every region. This page covers
the app half. The website and server half is in meshcore-insights and meshsonar-infra.

## How the street map is drawn

Every app map draws the street map through ONE layer, `lib/ui/map/basemap_layer.dart` (`BasemapLayer`). It uses
vector_map_tiles in raster mode: each Protomaps vector tile (`api.meshsonar.com/basemap/t/<archive>/{z}/{x}/{y}.bin`, cached at
Cloudflare, 0.1 to 0.3 s) is parsed on 4 worker isolates, then prepared and drawn on the UI thread into an image that
flutter_map shows. Downloads go through `MeshTileProvider` and its `TileFetchGate` (`lib/ui/map/tile_source.dart`). CarPlay
uses Apple's map (CPPointOfInterestTemplate) and loads none of these tiles.

## What was measured (real CMH and AUS tiles, z12 to z14, real styles, cloud CPU, flutter_tester)

Per 256-point tile drawn at 2x: read 3 to 5 ms, prepare 3 to 6 ms, draw 4 to 7 ms, image 12 to 18 ms (software here, GPU on a
phone). Tiles are 40 to 120 KB gzipped at city zooms. Then:

1. **4x the tiles the website loads.** 256-point tiles: an iPhone screen with flutter_map's one-tile pan ring is about 35 to 48
   tiles, about 2 MB at a city zoom. With coverage on, the base and the names pass draw each tile twice.
2. **A PNG save in the critical path.** The package encoded every drawn tile to PNG for its disk cache (about 25 ms and 230 KB a
   tile) and awaited that before the tile was shown. The 50 MB cache held about 200 tiles, so it churned.
3. **Edge of the screen first.** flutter_map asks for tiles middle first; the gate served the newest request first, so inside
   one screen the pan ring's edge tiles went out first and the middle came last.
4. **6 downloads at once** (10 on an iPad) over HTTP/1.1, shared with Satellite imagery.
5. **8 tiles in progress** (4 workers x 2), each holding its place while it downloaded.

## What changed

| | before | after |
|---|---|---|
| Tile size | 256 pt at the map zoom | 512 pt one zoom down (`TileOffset.mapbox`, honoured in raster mode by the vendored package; grid tile (z,x,y) loads vector tile (z-1,x,y), `TileLoader.vectorTileFor`) |
| Tiles for an iPhone 17 Pro screen (402 x 874 pt), z13 | 35 (15 in view + the pan ring) | 6 (in view only, as MapLibre; panBuffer 0, keepBuffer 3) |
| Bytes for that screen (CMH/AUS tiles avg ~60-75 KB) | ~2.1 MB | ~0.45 MB |
| Draw cost per tile (cloud CPU, road dark) | ~30 ms + 25 ms PNG | ~60 ms, no PNG |
| PNG disk cache | every tile, awaited before it showed | read first; written after the tile shows, one at a time; key carries the tile size; 200 MB |
| Order | newest request first (edge first) | newest burst first, middle first inside it |
| Downloads at once | 6 phone / 10 iPad | 12 / 16 |
| Tiles in progress | 8 | 16 |

The 512-point tile is styled at the zoom it is shown at (tile zoom + 1) with a zoom scale of 2, so line widths and text keep their
point sizes; past z14 the z14 data is cut and drawn larger, as before. The map is still drawn up to zoom 19.

Benchmark scripts are not kept in the repo; rerun them with the steps above (fetch tiles with curl, time
`VectorTileReader`, `TilesetPreprocessor`, `Renderer.render`, `Picture.toImage` in a `flutter test`).
