// What the app fetches over the phone's internet for a Bluetooth transfer to a MeshSonar radio
// (lib/core/msradio/radio_file_transfer.dart):
//   * map packs: the catalog the radio itself reads, https://meshsonar.com/firmware/maps/index.txt, one region per line,
//     `slug|name|lat|lon|west|south|east|north|size|sha256|file` (meshsonar-firmware docs/map-packs.md,
//     tools/regionpacks.py), the pack at /firmware/maps/<file>;
//   * firmware: the board's stable feed https://meshsonar.com/firmware/<slug>/stable.json (MSOta.cpp), slug = the board id
//     with '-' for '_' (heltec_v4_touch -> heltec-v4-touch, heltec_v4_r8_touch -> heltec-v4-r8-touch).
// Every download is checked against the SHA-256 (and size) the catalog or feed gives before it goes to the radio.
// Pure Dart: no Flutter imports.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../user_agent.dart';

const String msFirmwareBase = 'https://meshsonar.com/firmware';
final Uri msMapIndexUrl = Uri.parse('$msFirmwareBase/maps/index.txt');

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

class MapPackEntry {
  final String slug, name, sha256, file;
  final double lat, lon, west, south, east, north;
  final int size;
  const MapPackEntry({
    required this.slug,
    required this.name,
    required this.lat,
    required this.lon,
    required this.west,
    required this.south,
    required this.east,
    required this.north,
    required this.size,
    required this.sha256,
    required this.file,
  });

  Uri get url => Uri.parse('$msFirmwareBase/maps/${Uri.encodeComponent(file)}');
  bool contains(double la, double lo) => la >= south && la <= north && lo >= west && lo <= east;
  double get boxArea => (north - south).abs() * (east - west).abs();
  double distanceKm(double la, double lo) => haversineKm(lat, lon, la, lo);
}

double haversineKm(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * r * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
}

/// index.txt; lines that do not parse are skipped.
List<MapPackEntry> parseMapIndex(String text) {
  final out = <MapPackEntry>[];
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final f = line.split('|');
    if (f.length < 11) continue;
    final nums = [for (var i = 2; i <= 7; i++) double.tryParse(f[i])];
    final size = int.tryParse(f[8]);
    final sha = f[9].trim().toLowerCase();
    final file = f[10].trim();
    if (nums.any((x) => x == null) || size == null || size <= 0 || !_hex64.hasMatch(sha) || file.isEmpty || file.contains('/')) continue;
    out.add(MapPackEntry(
      slug: f[0].trim(),
      name: f[1].trim(),
      lat: nums[0]!,
      lon: nums[1]!,
      west: nums[2]!,
      south: nums[3]!,
      east: nums[4]!,
      north: nums[5]!,
      size: size,
      sha256: sha,
      file: file,
    ));
  }
  return out;
}

/// The pack to suggest, as the radio picks it (MSMapDl): the region whose box holds the position (smallest box where
/// boxes overlap), else the nearest one; null without a position.
MapPackEntry? suggestMapPack(List<MapPackEntry> packs, {double? lat, double? lon}) {
  if (packs.isEmpty || lat == null || lon == null) return null;
  final inside = packs.where((p) => p.contains(lat, lon)).toList()..sort((a, b) => a.boxArea.compareTo(b.boxArea));
  if (inside.isNotEmpty) return inside.first;
  return (List.of(packs)..sort((a, b) => a.distanceKm(lat, lon).compareTo(b.distanceKm(lat, lon)))).first;
}

/// Nearest first with a position, A-Z without.
List<MapPackEntry> sortMapPacks(List<MapPackEntry> packs, {double? lat, double? lon}) {
  final l = List.of(packs);
  if (lat == null || lon == null) {
    l.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  } else {
    l.sort((a, b) => a.distanceKm(lat, lon).compareTo(b.distanceKm(lat, lon)));
  }
  return l;
}

/// The radio's firmware feed folder. [boardId] is the MeshSonar board id (Wi-Fi /info `board`, MS_FW_BOARD); without it
/// the MeshCore board name from DEVICE_INFO decides (`Heltec V4 R8 TFT` -> R8, any other `Heltec V4...` -> V4). Stock
/// MeshCore gives the same names, so ask only for a radio whose version says MeshSonar (MeshSonarFw).
String? msBoardSlug({String? boardId, String? boardName}) {
  final id = boardId?.trim().toLowerCase() ?? '';
  if (RegExp(r'^[a-z0-9_\-]+$').hasMatch(id)) return id.replaceAll('_', '-');
  final n = boardName?.trim().toLowerCase() ?? '';
  if (n == 'lilygo t-deck') return 'lilygo-tdeck';
  if (n == 'elecrow thinknode m9') return 'thinknode-m9';
  if (!n.contains('heltec') || !n.contains('v4')) return null;
  return RegExp(r'\br8\b').hasMatch(n) ? 'heltec-v4-r8-touch' : 'heltec-v4-touch';
}

Uri msFirmwareFeedUrl(String slug, {String channel = 'stable'}) => Uri.parse('$msFirmwareBase/$slug/$channel.json');

class FirmwareOffer {
  final String version, url, sha256, notes, minVersion, board;
  final int size, build;
  const FirmwareOffer({
    required this.version,
    required this.url,
    required this.sha256,
    required this.size,
    this.build = 0,
    this.notes = '',
    this.minVersion = '',
    this.board = '',
  });

  /// The feed, checked as the radio checks it (MSOta.cpp): a version, an https link, a SHA-256, a size. Null otherwise.
  static FirmwareOffer? tryParse(String body) {
    Object? j;
    try {
      j = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (j is! Map) return null;
    final m = j;
    String s(String k) => m[k] is String ? (m[k] as String).trim() : '';
    int n(String k) => m[k] is num ? (m[k] as num).toInt() : 0;
    final o = FirmwareOffer(
      version: s('version'),
      url: s('url'),
      sha256: s('sha256').toLowerCase(),
      size: n('size'),
      build: n('build'),
      notes: s('notes'),
      minVersion: s('min_version'),
      board: s('board'),
    );
    if (o.version.isEmpty || !o.url.startsWith('https://') || !_hex64.hasMatch(o.sha256) || o.size <= 0) return null;
    return o;
  }

  /// [radioVersion] may install it (min_version).
  bool allowedFrom(String radioVersion) => minVersion.isEmpty || compareVersions(radioVersion, minVersion) >= 0;
}

/// Dotted numeric versions (`0.2.0`); a missing or non-numeric part counts as 0.
int compareVersions(String a, String b) {
  List<int> p(String v) => v.split(RegExp(r'[.\-+]')).take(3).map((x) => int.tryParse(x) ?? 0).toList();
  final x = p(a), y = p(b);
  for (var i = 0; i < 3; i++) {
    final c = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (c != 0) return c;
  }
  return 0;
}

class DownloadFailed implements Exception {
  final String message;
  const DownloadFailed(this.message);
  @override
  String toString() => message;
}

/// Fetches over the phone's internet. Only https://meshsonar.com/firmware (the feed and catalog above, and the files they
/// name). With no [client] it makes its own, which [close] closes; a client passed in (tests) belongs to the caller.
class RadioDownloads {
  final http.Client client;
  final bool _ownsClient;
  final Duration timeout;
  RadioDownloads({http.Client? client, this.timeout = const Duration(seconds: 30)})
      : client = client ?? http.Client(),
        _ownsClient = client == null;

  /// Closes the client this made itself; never one passed in.
  void close() {
    if (_ownsClient) client.close();
  }

  Map<String, String> get _headers => {'User-Agent': AppUserAgent.value};

  Future<String> text(Uri url) async {
    http.Response r;
    try {
      r = await client.get(url, headers: _headers).timeout(timeout);
    } catch (_) {
      throw const DownloadFailed('Could not reach MeshSonar. Check this phone\'s internet.');
    }
    if (r.statusCode != 200) throw DownloadFailed('MeshSonar answered ${r.statusCode} for ${url.path}.');
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  Future<List<MapPackEntry>> mapPacks() async {
    final l = parseMapIndex(await text(msMapIndexUrl));
    if (l.isEmpty) throw const DownloadFailed('The map pack list is empty.');
    return l;
  }

  Future<FirmwareOffer> firmware(String slug) async {
    final o = FirmwareOffer.tryParse(await text(msFirmwareFeedUrl(slug)));
    if (o == null) throw const DownloadFailed('The update feed is not valid.');
    return o;
  }

  /// The file at [url], refused unless it is [size] bytes with [sha256]. [onProgress] gets (received, size).
  Future<Uint8List> verified(Uri url, {required int size, required String sha256, void Function(int, int)? onProgress}) async {
    final req = http.Request('GET', url)..headers.addAll(_headers);
    http.StreamedResponse r;
    try {
      r = await client.send(req).timeout(timeout);
    } catch (_) {
      throw const DownloadFailed('Could not reach MeshSonar. Check this phone\'s internet.');
    }
    if (r.statusCode != 200) throw DownloadFailed('MeshSonar answered ${r.statusCode} for ${url.path}.');
    final out = BytesBuilder(copy: false);
    try {
      await for (final c in r.stream.timeout(timeout)) {
        out.add(c);
        if (out.length > size) throw const DownloadFailed('The file is bigger than the list says.');
        onProgress?.call(out.length, size);
      }
    } on DownloadFailed {
      rethrow;
    } catch (_) {
      throw const DownloadFailed('The download stopped. Check this phone\'s internet and try again.');
    }
    final bytes = out.toBytes();
    if (bytes.length != size) throw const DownloadFailed('The download is incomplete.');
    if (crypto.sha256.convert(bytes).toString() != sha256.toLowerCase()) {
      throw const DownloadFailed('The download is damaged (SHA-256 does not match).');
    }
    return bytes;
  }
}
