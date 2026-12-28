// The "New and quiet repeaters" layer's choices and data (website: /map?nq=, docs/map-rules.md there). The choices are kept as the
// layer's mode in [MapLayerState] in the website's words: `24h`, `72h`, `7d`, with `-new` or `-quiet` behind it for one kind only.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/v1/region_board_api.dart';
import 'repeater_map_source.dart' show MapFeedState, RosterRegion;

/// The layer's id (registry, layer prefs, `meshsonar://` links).
const String kNewQuietLayerId = 'newquiet';

/// The times on the map, in days, with the words on their buttons.
const List<(int days, String label)> kNewQuietTimes = [(1, '24 Hours'), (3, '72 Hours'), (7, '7 Days')];

@immutable
class NewQuietChoice {
  final int days;
  final bool fresh, quiet;
  const NewQuietChoice({this.days = 7, this.fresh = true, this.quiet = true});

  static NewQuietChoice parse(String? mode) {
    final m = RegExp(r'^(24h|72h|7d)(-new|-quiet)?$').firstMatch(mode ?? '');
    if (m == null) return const NewQuietChoice();
    return NewQuietChoice(days: switch (m[1]) { '24h' => 1, '72h' => 3, _ => 7 }, fresh: m[2] != '-quiet', quiet: m[2] != '-new');
  }

  String get mode => '${switch (days) { 1 => '24h', 3 => '72h', _ => '7d' }}${fresh && quiet ? '' : fresh ? '-new' : '-quiet'}';
  String get timeLabel => kNewQuietTimes.firstWhere((t) => t.$1 == days).$2;

  NewQuietChoice withDays(int d) => NewQuietChoice(days: d, fresh: fresh, quiet: quiet);

  /// Switches one kind; the last one that is on stays on.
  NewQuietChoice toggleFresh() => fresh && !quiet ? this : NewQuietChoice(days: days, fresh: !fresh, quiet: quiet);
  NewQuietChoice toggleQuiet() => quiet && !fresh ? this : NewQuietChoice(days: days, fresh: fresh, quiet: !quiet);

  @override
  bool operator ==(Object other) => other is NewQuietChoice && other.mode == mode;
  @override
  int get hashCode => mode.hashCode;
}

/// Reads the viewed region's board while the layer is on: once, again every 5 minutes, and every 5 seconds while the server is still
/// reading the dates (at most 12 times).
class NewQuietFeed extends ChangeNotifier {
  NewQuietFeed({DateTime Function()? clock}) : clock = clock ?? DateTime.now;
  final DateTime Function() clock;

  /// Test seam.
  static Future<RegionBoard> Function(String baseUrl) fetcher = fetchRegionBoard;

  RosterRegion? _region;
  RegionBoard? _board;
  MapFeedState _state = MapFeedState.idle;
  Timer? _timer;
  int _seq = 0, _waits = 0;
  bool _disposed = false;

  RosterRegion? get region => _region;
  RegionBoard? get board => _board;
  MapFeedState get state => _state;

  /// Follows [region]; null = the layer is off or no region is viewed.
  void follow(RosterRegion? region) {
    if (region?.slug == _region?.slug) return;
    _region = region;
    _board = null;
    _state = MapFeedState.idle;
    _waits = 0;
    _timer?.cancel();
    _seq++;
    if (region != null) unawaited(load());
  }

  Future<void> load() async {
    final r = _region;
    if (r == null || _disposed) return;
    final seq = ++_seq;
    _timer?.cancel();
    if (_board == null) _state = MapFeedState.loading;
    notifyListeners();
    try {
      final b = await fetcher(r.baseUrl);
      if (_disposed || seq != _seq) return;
      _board = b;
      _state = MapFeedState.ready;
    } on BoardNotOffered {
      if (_disposed || seq != _seq) return;
      _state = MapFeedState.unsupported;
    } catch (_) {
      if (_disposed || seq != _seq) return;
      _state = _board == null ? MapFeedState.failed : MapFeedState.stale;
    }
    if (_state != MapFeedState.unsupported && _state != MapFeedState.failed) {
      final waiting = _board?.datesReady == false && _waits < 12;
      if (waiting) _waits++;
      _timer = Timer(waiting ? const Duration(seconds: 5) : const Duration(minutes: 5), () => unawaited(load()));
    }
    notifyListeners();
  }

  // The two lists for one choice of days, worked out once per board and minute.
  (RegionBoard, int, int)? _for;
  List<BoardRow> _fresh = const [], _quiet = const [];
  void _work(int days) {
    final b = _board;
    if (b == null) {
      _for = null;
      _fresh = _quiet = const [];
      return;
    }
    final now = clock();
    final k = (b, days, now.millisecondsSinceEpoch ~/ 60000);
    if (_for == k) return;
    _for = k;
    _fresh = b.fresh(days, now);
    _quiet = b.quiet(days, now);
  }

  List<BoardRow> fresh(int days) {
    _work(days);
    return _fresh;
  }

  List<BoardRow> quiet(int days) {
    _work(days);
    return _quiet;
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
