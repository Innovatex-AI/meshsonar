# Map performance: how it is measured, what was slow, what changed

Benchmark: `integration_test/map_jank_benchmark_test.dart` (run on an iOS simulator; see its header). It starts the real Harness app, plays a generated 20-minute car route (test/support/gps_route.dart: ~15 m/s, turns, red lights, 1 Hz fixes, jitter, accuracy 5..45 m, 3..8 s signal dips) through the Map tab with 3,934 network hex cells, 60 repeaters and a 300-ping history, and records frame cost (max of build and raster, `SchedulerBinding.addTimingsCallback`), event-loop lag (4 ms probe), puck updates per second, the arrow's per-frame step against the true route and its position on the screen.

## Measurements (90 s window, iPhone 17 Pro simulator on a loaded M-series Mac, 60 Hz)

| | before | after |
|---|---|---|
| frame p50 / p95 / p99 | 3.7 / 15.9 / 24.5 ms | 3.5 / 8.2 / 14.6 ms |
| worst frame | 137.6 ms | 23 ms |
| frames > 16.7 ms / > 50 ms | 240 / 2 | 24 / 0 |
| UI event-loop lag p99 / worst | 27 / 142 ms | 15 / 30 ms (two of nine runs showed a lone 91 and 108 ms spike while other builds ran on the machine; none with the frames) |
| puck updates | 29 per s (30 ms timer) | 59.8 per s = every frame |
| puck hops (> 3x the expected step) | 8 (biggest 17.6 m) | 0 (biggest frame step 0.9 m) |
| steps against the course | 14 | 0 |
| arrow position on screen while following | n/a (camera stepped 30x/s) | std 0.0000000002 px |

Simulator numbers are a floor: a phone is several times slower, so the margins matter more than the absolutes. With the cells removed the old build was already at p95 8.1 ms: the cell layer was ~8 ms of the p95 and ~110 ms of the worst frame.

## Baseline for the Drive redesign (spike S2, WP0, Nov 2 2026): the UNMODIFIED app before the SF Pro swap

Same benchmark (`map_jank_benchmark_test.dart`, 90 s, 60 repeaters, 3,934 network cells, 312 pings, no base tiles), run on `main` at `120dd79` on the **iPhone 17 Pro simulator (iOS 26.5), 60 Hz, Mac on the external HDD with other builds running**, before any WP0 code existed (`BENCH_NAME=wp0_baseline`).

| | simulator baseline |
|---|---|
| frame p50 / p95 / p99 | 3.12 / 7.39 / 13.74 ms |
| worst frame | 21.63 ms |
| build p95 / raster p95 | 7.39 / 1.99 ms |
| frames > 16 ms / > 8 ms / > 50 ms | 19 / 210 / 0 (of 5,312) |
| UI event-loop lag p95 / p99 / worst | 7 / 14 / 28 ms |
| puck updates per s | 60.1 (every frame), 0 big hops, 0 backwards steps |
| puck error vs route p50 / p95 / max | 3.4 / 29.3 / 44.2 m |

The Drive plan's gate for WP2 is "p95 <= 10 ms" against this baseline. **Real-phone baseline (120 Hz and 60 Hz, `flutter drive --profile`) is NOT captured yet**: Andy's iPhone was `unavailable` in `xcrun devicectl list devices` when WP0 ran (only the iPad was connected). It is a checklist line for Andy's A1 checkpoint in HANDOFF section 105. Run: `flutter drive --profile --driver=test_driver/integration_test.dart --target=integration_test/map_jank_benchmark_test.dart -d <iphone id> --dart-define=BENCH_SECONDS=90 --dart-define=BENCH_NAME=phone_baseline` (add `--dart-define=BENCH_REPEATERS=600` for the S5 sprite-atlas variant) on a build from `main` before the Drive redesign merges, and paste the table here.

## Drive WP2 (map core extraction, one map instance, new credit line), Nov 2 2026

Same benchmark, same iPhone 17 Pro simulator (60 Hz, HDD, other builds running), `BENCH_NAME=wp2`, branch `feat/drive-wp2-core`:

| | WP0 baseline | WP2 |
|---|---|---|
| frame p50 / p95 / p99 | 3.12 / 7.39 / 13.74 ms | 3.45 / 8.25 / 13.43 ms |
| worst frame | 21.63 ms | 22.36 ms |
| frames > 16 ms / > 8 ms / > 50 ms | 19 / 210 / 0 | 10 / 264 / 0 (of 5,285) |
| UI event-loop lag p95 / p99 / worst | 7 / 14 / 28 ms | 7 / 14 / 24 ms |
| puck updates per s, big hops, backwards | 60.1, 0, 0 | 59.8, 0, 0 |

p95 +11.6% against the baseline (gate: within 20% and <= 10 ms): passes.

## Where the time went (evidence)

1. `PolygonLayer` projected and culled every polygon on every camera move. The camera moved 30 times a second while following. (A/B: 3,934 cells vs 1: p95 15.9 vs 8.1 ms, worst 137 vs 26 ms.)
2. `DriveMapModel` notified the whole map every 20 m or 2 s: rebuilt thousands of `Polygon` objects with 4 colour lookups each, the ping markers and the labels.
3. `buildNetworkCells` (an FFI call per cell) ran on the UI isolate.
4. The old camera follow moved in 30 Hz steps and the puck ticked at 30 Hz, so on a 60/120 Hz screen the car moved in visible steps whatever the frame times.

Fixes: cached-picture cell layers (lib/ui/map/cell_raster_layer.dart), notifications every 100 m / 6 s, big cell sets built on another isolate, per-frame camera follow from the puck's own pose, bounds reports throttled to ~3 a second.

## Android tablet zoom lag and the blank Drive base map (map-perf, Nov 28 2026)

Reports: an Android tester, "any little zoom in or out took longer than expected to load"; on the `MS-Tab` emulator (API 36 tablet) the Drive base map at region zoom (about z8, Columbus, coverage on) stayed blank for 30 s and more while the Plan map at the same spot drew.

What was found in the code, and what changed:

1. **Base map reset on every Android connectivity event (the blank map).** The Drive and Network maps re-asked for every tile (`_tileReset`, which takes the vector base map off the map for a frame and mounts a new layer) on EVERY connectivity event that said "online". connectivity_plus 7.3 on Android sends one for every network capability change (`onCapabilitiesChanged`, signal and bandwidth updates) and one 0.5 s after the map subscribes. A remount while tiles are still loading strands them: the new layer gets the old layer's pending image stream from Flutter's image cache, the old render job then sees its cancel flag and throws `CancellationException`, and vector_map_tiles (`_FutureImageProvider`) leaves that stream unresolved, so the tile never draws while it stays in view. The slowest tiles (a z8 tile around Columbus is ~350 KB) are the ones in flight. Seen on MS-Tab with the old rule: one reset right after start, and a z8 tile stuck for 70 s with nothing logged (a huge stand-in "OHIO" label from a low zoom showed where it should be). Now the reset runs only on a return from offline (`coverage_map.dart`); two cold starts on MS-Tab then had no reset and a full base map. A genuine recovery after failed tiles still remounts the layer (that is how failed tiles are re-asked), with the same risk for tiles in flight at that moment; fixing that needs a change inside vector_map_tiles.
2. **Tile timeout.** `MeshTileProvider` cut a request at 8 s in total, body included: ten big tiles at once on a slow link all "failed". The timeout is now the longest wait for the answer to start and between two pieces of it, with 4 x that for the whole request.
3. **One request per tile for the base map and its names pass.** With coverage on, the base layer and the names-above-coverage layer read the same tile URL; both fetched it in full. Loads of the same URL at the same time now share one request.
4. **Names pass cost.** Its themes (`dataLabels`, `topoLabels`, `labels`) hold symbol layers only (10 or 11; no background, fill or line), so its tiles draw only text. What it still adds per tile: a second decode on the renderer's isolates, a second text-only render on the UI isolate, a toImage and a PNG write to the render cache. The base-only half has no text, so the text layout (the costliest part of a tile) happens once, as before the split. Not measured on a device: estimate only.
5. **Base map native zoom not lowered.** `VectorTileLayer(maximumZoom:)` sets both the TileLayer's `maxZoom` and `maxNativeZoom` (vector_map_tiles 9.0.0-beta.13 `grid_layer.dart`), and flutter_map draws nothing past `maxZoom`. Every map goes to zoom 18, so 17 would blank the base map from 17.5. It stays 19 (z15+ tiles cost a render each only when zoomed past 14.5). flutter_map 8.3.2 already keeps the previous zoom's ready tiles (ancestors up to 5 levels, children 2) on screen while a new zoom loads (`tile_image_view.dart` `renderTiles`), so no patch to its TileLayer settings was made.
6. **Coverage tiles on disk.** `CoverageTileStore` reads a tile from a 100 MB LRU file cache (`platform/coverage_tile_disk_cache.dart`) before the network, keyed by server, layer, preset, version token and z/x/y. Version tokens: `/api/coverage/meta` `tileVersions` (`m123`, `p45`, `h9`, `ms123.4`, `ps45.6`) per layer, sent as `v`; without them the global `version` (`heardVersion` for Heard) as before, and unversioned tiles never go to disk. The Map Definition's summary URL templates (`ladder.tiles.*.url`, `v={version}`) are parsed but not used to fetch: the summary layers go through the same client and token.
7. **Cell pictures on Android and tablets.** `CellRasterLayer` keeps 12 MP / repaint every 0.45 zoom levels on iPhone; on Android and on any screen with shortest side >= 600 it is at most 4 MP and repaints every 0.7 levels (`CellRasterBudget`).
8. **Per-frame work.** `BasemapLayer` works out its source only when the visible tile set (or the server health) changes, and sizes the request queue only when the screen size changes; `CoverageTilesLayer` reuses its last result while the tiles in view, the store's revision and its inputs are unchanged.
9. **User-Agent.** Base map, Satellite and coverage requests send `MeshSonar/<version> (com.meshsonar.app)` (`core/user_agent.dart`).
