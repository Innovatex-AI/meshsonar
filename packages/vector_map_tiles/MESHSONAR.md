# MeshSonar's copy of vector_map_tiles 9.0.0-beta.13

Vendored from pub.dev (BSD-3-Clause, LICENSE kept; the package is discontinued) on 2026-12-19 for the app map speed fixes
(docs/MAP_SPEED.md). Example, gallery and tests were left out. Changes, each marked `MeshSonar:` in the code:

- `lib/src/grid/grid_layer.dart`: raster mode honours `tileOffset` (tile dimension, zoom offset, grid zooms from -offset to the maximum), and passes `panBuffer` /
  `keepBuffer` (new options in `vector_tile_layer.dart` and `options.dart`) and a 120 ms fade.
  `hideOverstretchedTile` (Dec 25) hides a tile drawn more than 4 times its size while the right ones load.
- `lib/src/raster/tile_loader.dart`: maps a 512-point grid tile (map zoom z) to the vector tile z-1 with the same x/y
  (`TileLoader.vectorTileFor`; flutter_map's zoomOffset changes only URLs) and styles it at the zoom it is shown at; the PNG disk cache is read first and written AFTER the tile shows, one at a time, keyed with the tile size ('t512'); at least 16 jobs
  in flight.
  A tile cancelled while its data loads no longer leaves an uncaught CancellationException.
