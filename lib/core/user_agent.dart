// The User-Agent the app's map tile requests carry (base map, Satellite imagery, coverage tiles): `MeshSonar/<version>
// (com.meshsonar.app)`, so a tile server can tell our traffic apart (OpenStreetMap-derived tile hosts ask every app for a
// real one). Pure Dart. The version is the build's own (package_info_plus, set once at start-up in app/wiring.dart); until
// it is known, and in tests, the agent carries no version: `MeshSonar (com.meshsonar.app)`. No other identifier is ever in it.
abstract final class AppUserAgent {
  /// The app id (iOS bundle id and Android application id).
  static const String appId = 'com.meshsonar.app';

  static String _version = '';

  /// Records the build's version ("0.48.1"); null or blank leaves it unknown. Anything but digits, dots, letters, '+' and '-'
  /// is dropped, so a header can never be broken by it.
  static void setVersion(String? version) {
    _version = (version ?? '').replaceAll(RegExp(r'[^0-9A-Za-z.+-]'), '');
  }

  /// `MeshSonar/0.48.1 (com.meshsonar.app)`, or `MeshSonar (com.meshsonar.app)` while the version is unknown.
  static String get value => _version.isEmpty ? 'MeshSonar ($appId)' : 'MeshSonar/$_version ($appId)';
}
