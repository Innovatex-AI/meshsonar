// Tools > Discover regions sends what it learns to the server, the same way a drive's repeater checks do
// (lib/core/wardrive_api.dart reportChecks, POST /api/cmh/repeater-checks): one result {key, kind: "regions", ok, regions}
// per repeater that answered (or clearly did not), so the website and other phones can show which region scopes it carries.
//
// Best effort and silent: no driver key, a server without `repeaterChecks`, or a failure = nothing sent, nothing shown.
// Privacy zones (lib/core/privacy_zones.dart) apply as for every other upload, failing closed: inside a zone, zones not read
// yet, or zones set but no recent phone position to check against = nothing leaves the phone.
import '../core/privacy_zones.dart';
import '../core/wardrive_api.dart';

class RegionAnswerUploader {
  final String? Function() driverKey;
  final WardriveApi Function() api;

  /// The phone's recent position, or null when none is known (sent as lat/lon when present).
  final ({double lat, double lon})? Function() position;

  /// The privacy-zone gate as it is now.
  final PrivacyZones Function() zones;

  /// False when the server says it has no repeater checks (`capabilities.repeaterChecks`).
  final bool Function() enabled;

  final void Function(String line)? log;

  RegionAnswerUploader({required this.driverKey, required this.api, required this.position, required this.zones, bool Function()? enabled, this.log})
      : enabled = enabled ?? _yes;

  static bool _yes() => true;

  /// At most this many regions per result (the server's limit).
  static const int maxRegions = 32;

  static final RegExp _hexKey = RegExp(r'^[0-9a-f]{64}$');

  /// Sends one repeater's answer: [regions] as it answered, or null for no answer. True when the server took it.
  /// Never throws.
  Future<bool> report(String repeaterKey, List<String>? regions) async {
    try {
      final key = repeaterKey.trim().toLowerCase();
      if (!_hexKey.hasMatch(key)) return false;
      final dk = driverKey();
      if (dk == null || dk.isEmpty || !enabled()) return false;
      final z = zones();
      final p = position();
      if (p != null ? z.hides(p.lat, p.lon) : (!z.loaded || z.zones.isNotEmpty)) return false;
      final clean = regions == null ? null : _clean(regions);
      await api().reportChecks(dk, [RepeaterCheckResult.regions(key, ok: clean != null, regions: clean)], lat: p?.lat, lon: p?.lon);
      log?.call('Discover regions: answer of ${key.substring(0, 8)} reported');
      return true;
    } catch (e) {
      log?.call('Discover regions: report failed ($e)');
      return false;
    }
  }

  /// Lowercase MeshCore region names (the wildcard "*" kept), no blanks or repeats, at most [maxRegions].
  static List<String> _clean(List<String> regions) {
    final out = <String>[];
    for (final r in regions) {
      final n = r.trim().toLowerCase();
      if (n.isEmpty || out.contains(n)) continue;
      out.add(n);
      if (out.length == maxRegions) break;
    }
    return out;
  }
}
