// Numbers about one saved drive, computed from its pings: distance, duration, heard %, SNR, repeaters.
// Pure functions (no widgets) so the drives list, the detail screen and tests share one definition.
import 'drive_analysis.dart' show countedPings, missedChecksNotKept;
import 'heard.dart' show RepeaterLookup, canonicalHeardIds, heardIdsOf;
import 'dart:math' as math;

import 'model.dart';
import 'signal_scale.dart';

export 'signal_scale.dart' show signalWord, signalWords;

/// Great-circle distance in metres (haversine, mean Earth radius).
double haversineM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371008.8;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// How often one repeater was heard during a drive.
class RepeaterCount {
  final String repeater; // hex key/prefix, lower case
  final int pings; // pings on which it was heard
  final double? bestSnr;
  const RepeaterCount(this.repeater, this.pings, this.bestSnr);
}

class DriveStats {
  final int pings;
  final int txPings;
  final int heard;

  /// An older drive that did not keep its missed checks: [txPings] is its floods only.
  final bool missedNotKept;
  final double distanceM;
  final Duration? duration;
  final double? bestSnr;
  final double? medianSnr;

  /// Echoes that came back through more than one repeater (hops > 1).
  final int multiHopEchoes;

  /// Most-heard first.
  final List<RepeaterCount> repeaters;

  /// One entry per tx ping in time order: true = something heard it.
  final List<bool> timeline;

  /// Best SNR per tx ping, same order as [timeline] (null = not heard or not measured).
  final List<double?> timelineSnr;

  const DriveStats({
    required this.pings,
    required this.txPings,
    required this.heard,
    this.missedNotKept = false,
    required this.distanceM,
    required this.duration,
    required this.bestSnr,
    required this.medianSnr,
    required this.multiHopEchoes,
    required this.repeaters,
    required this.timeline,
    this.timelineSnr = const [],
  });

  int? get heardPercent => txPings == 0 ? null : (100 * heard / txPings).round();

  /// [pings]: every ping of the drive with its unanswered checks (`allPingsOf`), so the counts and the distance are the drive
  /// report's. [lookup]: the known repeaters, so one heard under a short and a long ID counts once ([canonicalHeardIds]), as in the
  /// drive report.
  static DriveStats of(DriveSession session, List<DrivePing> pings, {RepeaterLookup? lookup}) {
    final sorted = List.of(pings)..sort((a, b) => a.ts.compareTo(b.ts));
    var dist = 0.0;
    for (var i = 1; i < sorted.length; i++) {
      final a = sorted[i - 1], b = sorted[i];
      dist += haversineM(a.lat, a.lon, b.lat, b.lon);
    }

    final tx = countedPings(sorted);
    final heard = tx.where((p) => !p.unanswered).length;

    // Per-ping best SNR (a ping's strongest echo), for best/median.
    final snrs = <double>[];
    final pingBestById = <String, double?>{};
    var multiHop = 0;
    final canon = canonicalHeardIds(heardIdsOf(sorted), lookup ?? RepeaterLookup.empty);
    final counts = <String, int>{};
    final best = <String, double>{};
    for (final p in sorted) {
      double? pingBest;
      final seen = <String>{};
      void hear(String rep, double? snr) {
        final k = canon[rep.toLowerCase()] ?? rep.toLowerCase();
        if (seen.add(k)) counts[k] = (counts[k] ?? 0) + 1;
        if (snr != null) {
          if (best[k] == null || snr > best[k]!) best[k] = snr;
          if (pingBest == null || snr > pingBest!) pingBest = snr;
        }
      }

      for (final e in p.echoes) {
        hear(e.repeater, e.snrDb);
        if ((e.hops ?? 0) > 1) multiHop++;
      }
      if (p.neighbor != null) hear(p.neighbor!.repeater, p.neighbor!.localSnrDb);
      if (pingBest != null) snrs.add(pingBest!);
      pingBestById[p.id] = pingBest;
    }
    snrs.sort();
    double? median;
    if (snrs.isNotEmpty) {
      final m = snrs.length ~/ 2;
      median = snrs.length.isOdd ? snrs[m] : (snrs[m - 1] + snrs[m]) / 2;
    }
    final reps = [for (final e in counts.entries) RepeaterCount(e.key, e.value, best[e.key])]
      ..sort((a, b) => b.pings != a.pings ? b.pings.compareTo(a.pings) : a.repeater.compareTo(b.repeater));

    Duration? dur;
    final end = session.endedAt ?? (sorted.isEmpty ? null : sorted.last.ts);
    if (end != null && !end.isBefore(session.startedAt)) dur = end.difference(session.startedAt);

    return DriveStats(
      pings: sorted.length,
      txPings: tx.length,
      heard: heard,
      missedNotKept: missedChecksNotKept(sorted),
      distanceM: dist,
      duration: dur,
      bestSnr: snrs.isEmpty ? null : snrs.last,
      medianSnr: median,
      multiHopEchoes: multiHop,
      repeaters: reps,
      timeline: [for (final p in tx) !p.unanswered],
      timelineSnr: [for (final p in tx) pingBestById[p.id]],
    );
  }
}

/// "1 h 05 min" / "12 min" / "45 s".
String formatDuration(Duration? d) {
  if (d == null) return '—';
  if (d.inMinutes < 1) return '${d.inSeconds} s';
  if (d.inHours < 1) return '${d.inMinutes} min';
  return '${d.inHours} h ${(d.inMinutes % 60).toString().padLeft(2, '0')} min';
}

/// How a drive went, in one of five words (Round 5 D-1, decision 7).
enum DriveVerdictKind {
  /// 80% of pings heard or more.
  good,

  /// 40 to 79%.
  patchy,

  /// Below 40%, at least one heard.
  poor,

  /// Pings sent, none heard.
  nothing,

  /// No ping to count (only listened, or an old drive with checks only): heard % does not apply.
  listenOnly,

  /// No pings at all.
  empty,
}

/// The one line that says how a drive went. The same text on the drive card, the drive detail header and the report
/// headline: "Good: heard on 3 of 3 pings, signal mostly good", "Patchy: heard on 12 of 30 pings", "Nothing answered",
/// "Listen-only drive".
class DriveVerdict {
  final DriveVerdictKind kind;
  final String line;
  const DriveVerdict(this.kind, this.line);

  /// Good from this share of pings heard (decision 7).
  static const double goodFrom = 0.80;

  /// Patchy from this share, poor below it.
  static const double patchyFrom = 0.40;

  /// [pings]: every ping of the drive; [txPings]: pings sent; [heard]: sent pings something answered; [pingSnr]: the
  /// best reply SNR of each sent ping (null = not heard or not measured). The strength word comes from their median.
  static DriveVerdict of({required int pings, required int txPings, required int heard, Iterable<double?> pingSnr = const [], bool missedNotKept = false}) {
    if (pings == 0) return const DriveVerdict(DriveVerdictKind.empty, 'No pings recorded');
    if (txPings == 0 && missedNotKept) return const DriveVerdict(DriveVerdictKind.listenOnly, 'Missed checks not kept');
    if (txPings == 0) return const DriveVerdict(DriveVerdictKind.listenOnly, 'Listen-only drive');
    if (heard == 0) return const DriveVerdict(DriveVerdictKind.nothing, 'Nothing answered');
    final f = heard / txPings;
    final kind = f >= goodFrom ? DriveVerdictKind.good : (f >= patchyFrom ? DriveVerdictKind.patchy : DriveVerdictKind.poor);
    final word = switch (kind) { DriveVerdictKind.good => 'Good', DriveVerdictKind.patchy => 'Patchy', _ => 'Poor' };
    final measured = [for (final v in pingSnr) if (v != null && v.isFinite) v]..sort();
    String strength = '';
    if (measured.isNotEmpty) {
      final m = measured.length ~/ 2;
      final median = measured.length.isOdd ? measured[m] : (measured[m - 1] + measured[m]) / 2;
      strength = ', signal ${measured.length == 1 ? '' : 'mostly '}${signalWord(median).toLowerCase()}'; // "signal": "Good: …, mostly weak" reads as a contradiction
    }
    return DriveVerdict(kind, '$word: heard on $heard of $txPings ping${txPings == 1 ? '' : 's'}$strength');
  }

  /// From a drive's stats.
  static DriveVerdict ofStats(DriveStats s) => of(pings: s.pings, txPings: s.txPings, heard: s.heard, pingSnr: s.timelineSnr, missedNotKept: s.missedNotKept);
}
