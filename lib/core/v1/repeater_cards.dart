// The cards of a list of repeaters in one read (`GET /v1/repeater-cards?keys=`, site from Dec 27 2026): each one's facts, the same as
// `/v1/nodes/{key}/checkup`, with the small series its card draws. A server without it answers 404, and the caller reads the facts
// one by one ([FactsRead]).
// Pure Dart: no Flutter imports.
import 'dart:async';

import 'nodes_api.dart';

class RepeaterCardSeries {
  /// (when, mV), oldest first.
  final List<(DateTime, int)> battery;

  /// The last 168 hours, oldest first: packets heard from it or through it; null = the region heard nothing in that hour.
  final List<int?> hours;
  const RepeaterCardSeries({this.battery = const [], this.hours = const []});

  factory RepeaterCardSeries.fromJson(Object? d) {
    final m = d is Map ? d : const {}, h = m['hours'], b = m['battery'];
    return RepeaterCardSeries(
      battery: [
        for (final p in b is List ? b : const [])
          if (p is List && p.length > 1 && p[1] is num)
            if (v1Time(p[0]) case final at?) (at, (p[1] as num).toInt()),
      ],
      hours: [for (final n in h is Map && h['packets'] is List ? h['packets'] as List : const []) n is num ? n.toInt() : null],
    );
  }
}

typedef RepeaterCard = ({RepeaterFacts facts, RepeaterCardSeries series});

/// Reads the cards of [keys] until the server has them all. [onCards] gets each answer's cards; [onNone] says that this server has no such
/// read, or that it failed before a first answer. [cancel] stops it.
class RepeaterCardsRead {
  final NodesApi api;
  final List<String> keys;
  final void Function(Map<String, RepeaterCard> cards) onCards;
  final void Function() onNone;

  /// The last answer is in.
  final void Function()? onOver;
  static const waits = [Duration(seconds: 3), Duration(seconds: 4), Duration(seconds: 8), Duration(seconds: 20)];
  Timer? _timer;
  var _asked = 0, _over = false, _had = false;
  RepeaterCardsRead(this.api, this.keys, {required this.onCards, required this.onNone, this.onOver}) {
    unawaited(_read());
  }

  static Map<String, RepeaterCard> parse(Object? d) => {
        for (final c in d is Map && d['cards'] is List ? d['cards'] as List : const [])
          if (c is Map && c['key'] is String) (c['key'] as String).toLowerCase(): (facts: RepeaterFacts.fromJson(c), series: RepeaterCardSeries.fromJson(c['series'])),
      };

  Future<void> _read() async {
    try {
      final e = await api.v1.get('repeater-cards', parse, query: {'keys': keys.take(50).join(',')});
      if (_over) return;
      _had = true;
      onCards(e.data);
      if (FactsRead.whole(e)) return _end();
    } on V1Error catch (e) {
      if (_over) return;
      if (e.notFound || e.offline) return _none();
    } catch (_) {
      if (_over) return;
      return _none();
    }
    if (_asked >= waits.length) return _none();
    _timer = Timer(waits[_asked++], () => unawaited(_read()));
  }

  void _none() {
    _end();
    if (!_had) onNone();
  }

  void _end() {
    cancel();
    onOver?.call();
  }

  bool get over => _over;

  void cancel() {
    _over = true;
    _timer?.cancel();
  }
}
