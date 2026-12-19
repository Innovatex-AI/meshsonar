# MeshSonar's copy of vector_map_tiles 9.0.0-beta.13

Vendored from pub.dev (BSD-3-Clause, LICENSE kept; the package is discontinued) on 2026-12-19 for the app map speed fixes
(docs/MAP_SPEED.md). Example, gallery and tests were left out. Changes, each marked `MeshSonar:` in the code:

- `lib/src/grid/grid_layer.dart`: raster mode honours `tileOffset` (tile dimension and zoom offset), and passes `panBuffer` /
  `keepBuffer` (new options in `vector_tile_layer.dart` and `options.dart`) and a 120 ms fade.
- `lib/src/raster/tile_loader.dart`: styles a tile at the zoom it is shown at; no PNG disk cache read or write; at least 16 jobs
  in flight.
  A tile cancelled while its data loads no longer leaves an uncaught CancellationException.
