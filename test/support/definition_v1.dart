import 'dart:io';

import 'package:meshsonar/core/map_definition.dart';

/// Version 1 of the Map Definition: no tool styles, page presets, path symbols or basemap variable. For the tests about what a map
/// does when the definition does not say; the app's own copy is version 2 ([MapDefinition.bundled]).
final MapDefinition definitionV1 = MapDefinition.parse(File('test/fixtures/map_v2/definition-v1.json').readAsStringSync());
