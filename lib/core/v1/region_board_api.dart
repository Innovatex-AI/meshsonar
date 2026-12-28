// `GET /v1/board` on a region's host (site: src/server/v1/endpoints/board.ts, src/lib/region/board.ts): every repeater of the
// region with when it was first and last heard and when it went quiet. The "New and quiet repeaters" map layer reads it.
// New = first heard in the time picked, by a date the server is sure of. Quiet = 72 hours without an observer, a path or a drive.
// Pure Dart: no Flutter imports.
import 'network_api.dart';

/// How the newest sign of a repeater reached MeshSonar: its own packet, a packet it passed on, or an answer to a drive.
enum HeardHow { observer, path, drive }

class BoardRow {
  /// The whole public key, lower case.
  final String key;
  final String? name;
  final bool isRoom;
  final ({double lat, double lon})? position;
  final DateTime? firstHeardAt, lastHeardAt, lastDriveAt, wentQuietAt;

  /// False: the server's records had begun less than a week before [firstHeardAt], so the repeater may be older.
  final bool firstHeardSure;
  final HeardHow? lastHeardHow;
  const BoardRow({
    required this.key,
    this.name,
    this.isRoom = false,
    this.position,
    this.firstHeardAt,
    this.firstHeardSure = false,
    this.lastHeardAt,
    this.lastHeardHow,
    this.lastDriveAt,
    this.wentQuietAt,
  });

  String get label => name == null || name!.trim().isEmpty ? 'No name' : name!.trim();

  /// The ID shown with the name: always the first 2 bytes of the key.
  String get id => key.substring(0, 4).toUpperCase();

  static BoardRow? tryParse(Object? j) {
    if (j is! Map || j['key'] is! String || (j['key'] as String).length < 4) return null;
    final p = j['position'];
    final lat = p is Map && p['lat'] is num ? (p['lat'] as num).toDouble() : null;
    final lon = p is Map && p['lon'] is num ? (p['lon'] as num).toDouble() : null;
    return BoardRow(
      key: (j['key'] as String).toLowerCase(),
      name: j['name'] is String ? j['name'] as String : null,
      isRoom: j['role'] == 'room',
      position: lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180 ? null : (lat: lat, lon: lon),
      firstHeardAt: v1Time(j['firstHeardAt']),
      firstHeardSure: j['firstHeardSure'] == true,
      lastHeardAt: v1Time(j['lastHeardAt']),
      lastHeardHow: HeardHow.values.where((h) => h.name == j['lastHeardHow']).firstOrNull,
      lastDriveAt: v1Time(j['lastDriveAt']),
      wentQuietAt: v1Time(j['wentQuietAt']),
    );
  }
}

class RegionBoard {
  /// False while the server still reads the first-heard dates: ask again in a few seconds.
  final bool datesReady;
  final List<BoardRow> rows;
  const RegionBoard({this.datesReady = true, this.rows = const []});

  static RegionBoard parse(Object? data) {
    if (data is! Map || data['rows'] is! List) throw const FormatException('board data has no rows');
    return RegionBoard(datesReady: data['datesReady'] != false, rows: [for (final r in data['rows'] as List) ?BoardRow.tryParse(r)]);
  }

  /// Repeaters first heard in the last [days] days, newest first.
  List<BoardRow> fresh(int days, DateTime now) => _since(days, now, (r) => r.firstHeardSure ? r.firstHeardAt : null);

  /// Repeaters that went quiet in the last [days] days, newest first.
  List<BoardRow> quiet(int days, DateTime now) => _since(days, now, (r) => r.wentQuietAt);

  List<BoardRow> _since(int days, DateTime now, DateTime? Function(BoardRow) at) {
    final from = now.subtract(Duration(days: days));
    return [for (final r in rows) if (!r.isRoom && (at(r)?.isAfter(from) ?? false)) r]
      ..sort((a, b) {
        final d = at(b)!.compareTo(at(a)!);
        return d != 0 ? d : a.key.compareTo(b.key);
      });
  }
}

/// Thrown when the region's server is older than the board.
class BoardNotOffered implements Exception {
  const BoardNotOffered();
}

/// The board of the region at [baseUrl]. Throws [BoardNotOffered] on an older server, else [V1Error].
Future<RegionBoard> fetchRegionBoard(String baseUrl) async {
  final api = networkApiFactory(baseUrl);
  try {
    return (await api.v1.get('board', RegionBoard.parse)).data;
  } on V1NotLive {
    throw const BoardNotOffered();
  } on V1Error catch (e) {
    if (e.status == 404) throw const BoardNotOffered();
    rethrow;
  } finally {
    api.close();
  }
}
