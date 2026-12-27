// The drive report's numbers: what one drive's pings say about signal, replies, distance, speed and each repeater.
// The website computes the same figures in src/components/me/drive-analysis.ts (meshcore-insights); the two test files
// use the same drive, so a change to one side fails the other's test when it is copied over.
//
// Words used here:
//   flood          a ping on the #wardriving channel that repeaters pass on;
//   nearby check   a zero-hop discovery. One nobody answered is stored as DrivePing.noAnswer and only comes in when the
//                  caller passes it (DriveStore.pings leaves it out);
//   sent           floods and nearby checks; answered = something replied;
//   overheard      a packet the phone heard that was no reply to a ping (kind rx);
//   direct         heard from the repeater itself. A reply that came through another repeater carries that repeater's
//                  signal, so it counts as an answer but its SNR and RSSI are never used.
// A repeater is only named when its id fits one known repeater; the others are counted, not guessed.
// Values are SI; the UI converts through lib/core/units.dart. Pure Dart: no Flutter imports.
import 'dart:math' as math;

import 'heard.dart';
import 'model.dart';
import 'privacy_zones.dart';
import 'signal_scale.dart';
import 'units.dart' show mileMarksM;

/// Below this the car counts as stopped, m/s.
const double stoppedBelowMps = 1;

/// Seconds without any ping after which the time between two pings is not counted as driving.
const int movingGapS = 300;

/// Width of one bar of the SNR histogram, dB. Its edges fall on the signal bands' edges.
const double snrBinDb = 2.5;

/// Edges of the reply time groups, milliseconds. The last group is open-ended.
const List<int> replyTimeEdgesMs = [0, 500, 1000, 2000];

/// Middle value of [values] (any order); null when empty.
double? medianOf(Iterable<double> values) {
  final v = values.toList()..sort();
  if (v.isEmpty) return null;
  final m = v.length ~/ 2;
  return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
}

/// Which of [pings] (time order) must not show where they were made, on anything that is shared: inside a privacy
/// zone, or within [trimM] of the start or the end, along the route and in a straight line. The website's publicMask
/// (src/components/me/trim.ts) and the server follow the same rule.
List<bool> hiddenPlaces(List<DrivePing> pings, {double trimM = 0, List<PrivacyZone> zones = const []}) {
  if (pings.isEmpty) return const [];
  final along = List.filled(pings.length, 0.0);
  for (var i = 1; i < pings.length; i++) {
    along[i] = along[i - 1] + haversineM(pings[i - 1].lat, pings[i - 1].lon, pings[i].lat, pings[i].lon);
  }
  final first = pings.first, last = pings.last, total = along.last;
  return [
    for (final (i, p) in pings.indexed)
      zones.any((z) => haversineM(z.lat, z.lon, p.lat, p.lon) <= z.radiusM) ||
          (trimM > 0 &&
              (along[i] < trimM ||
                  total - along[i] < trimM ||
                  haversineM(first.lat, first.lon, p.lat, p.lon) < trimM ||
                  haversineM(last.lat, last.lon, p.lat, p.lon) < trimM)),
  ];
}

/// A flood carries its tag or its packet hash.
bool isTagged(DrivePing p) => p.wireTag != null || p.pktHash != null;

/// Whether a sent ping was a nearby check. Drives from before floods had tags ([driveHasTags] false) sent only floods,
/// apart from the checks that measured a neighbor.
bool isCheckPing(DrivePing p, {required bool driveHasTags}) =>
    p.kind == PingKind.tx && (p.noAnswer || (!isTagged(p) && (driveHasTags || p.neighbor != null)));

/// Drives from before this day kept only the nearby checks that were answered. A share that counts them would look
/// better than it was.
final DateTime checksKeptFrom = DateTime.utc(2026, 12, 20);

/// Whether a drive is from before [checksKeptFrom] and has nearby checks, so its missed ones are not known.
bool missedChecksNotKept(List<DrivePing> all) {
  if (all.isEmpty || all.any((p) => p.noAnswer)) return false;
  final tagged = all.any(isTagged), first = all.map((p) => p.ts).reduce((a, b) => a.isBefore(b) ? a : b);
  return first.isBefore(checksKeptFrom) && all.any((p) => isCheckPing(p, driveHasTags: tagged));
}

/// The pings a drive's counts are made of, in the order given: floods and nearby checks, answered or not. A drive whose
/// missed checks were not kept counts its floods only. The drives list, the week line, the live drive, the ping log and the
/// report all count these. [all]: every ping, with the unanswered checks.
List<DrivePing> countedPings(List<DrivePing> all) {
  final floodsOnly = missedChecksNotKept(all), tagged = all.any(isTagged);
  return [for (final p in all) if (p.kind == PingKind.tx && !(floodsOnly && isCheckPing(p, driveHasTags: tagged))) p];
}

/// How many of a group of pings were answered.
class Answered {
  final int answered, sent;
  const Answered(this.answered, this.sent);
  double? get fraction => sent == 0 ? null : answered / sent;
  int? get percent => sent == 0 ? null : (100 * answered / sent).round();

  @override
  bool operator ==(Object other) => other is Answered && other.answered == answered && other.sent == sent;
  @override
  int get hashCode => Object.hash(answered, sent);
  @override
  String toString() => '$answered of $sent';
}

/// One ping sent, as the map and the timeline draw it.
class SentPing {
  final DrivePing ping;

  /// Metres driven when it was sent.
  final double alongM;
  final bool isCheck, answered;

  /// The strongest direct reply; null when nothing answered or no direct reply carried an SNR.
  final double? snr;

  /// Different repeaters that replied.
  final int repeaters;

  /// The place may not be shown (see [hiddenPlaces]).
  final bool hidden;
  const SentPing({
    required this.ping,
    required this.alongM,
    required this.isCheck,
    required this.answered,
    required this.snr,
    required this.repeaters,
    required this.hidden,
  });

  /// 0 = no reply, 1 Edge to 5 Excellent, 6 = answered without a direct signal.
  int bandFor(int sf) => !answered ? 0 : (snr == null ? 6 : signalBand(snr!, sf: sf));
}

/// Everything one repeater did during the drive.
class RepeaterStats {
  /// The longest id it was heard under.
  final String id;
  final RepeaterMatch match;

  /// Pings it replied to, and packets of it that were only overheard.
  int replies = 0, overheard = 0;

  /// Direct readings.
  final List<double> replySnr = [], replyRssi = [], overheardSnr = [];

  /// Nearby checks that measured both ends: how the phone's radio heard it, and how it heard the radio.
  final List<(double, double)> bothWays = [];

  /// Distances at which it was heard directly, metres. Hidden places are left out.
  final List<double> distancesM = [];
  RepeaterStats(this.id, this.match);

  bool get named => match.known && match.ref!.name.trim().isNotEmpty;
  String get label => match.label;
  double? get medianReplySnr => medianOf(replySnr);
  double? get bestReplySnr => replySnr.isEmpty ? null : replySnr.reduce(math.max);
  double? get medianReplyRssi => medianOf(replyRssi);
  double? get medianOverheardSnr => medianOf(overheardSnr);
  double? get youHeardIt => medianOf([for (final b in bothWays) b.$1]);
  double? get itHeardYou => medianOf([for (final b in bothWays) b.$2]);
  double? get nearestM => distancesM.isEmpty ? null : distancesM.reduce(math.min);
  double? get farthestM => distancesM.isEmpty ? null : distancesM.reduce(math.max);
}

/// The longest part of the drive between two answered pings.
class ReplyGap {
  final DateTime from, to;
  final double meters;
  const ReplyGap(this.from, this.to, this.meters);
  Duration get duration => to.difference(from);
}

class DriveAnalysis {
  /// The spreading factor the signal words were worked out for.
  final int sf;
  final List<SentPing> sent;
  final Answered all, floods, checks;

  /// Sent pings per signal band: index 0 = no reply, 1 Edge to 5 Excellent, 6 = no direct signal.
  final List<int> byBand;

  /// Direct reply SNRs by lower edge of a [snrBinDb] wide bar.
  final Map<double, int> snrBins;

  /// Every direct reply whose repeater's position is known: distance in metres, SNR in dB.
  final List<(double, double)> snrByDistance;

  /// Median SNR per group of the distance edges passed to [compute]; null with fewer than three replies.
  final List<double?> medianByDistance;

  /// Replies per group of the speed edges passed to [compute].
  final List<Answered> bySpeed;

  /// Replies per group of [replyTimeEdgesMs], and the middle reply time.
  final List<int> byReplyTime;
  final double? medianReplyMs;

  /// Most replies first, then most overheard.
  final List<RepeaterStats> repeaters;

  /// Metres driven, and the time spent moving.
  final double distanceM;
  final Duration moving;

  /// Null when fewer than two pings were answered.
  final ReplyGap? longestGap;

  const DriveAnalysis({
    required this.sf,
    required this.sent,
    required this.all,
    required this.floods,
    required this.checks,
    required this.byBand,
    required this.snrBins,
    required this.snrByDistance,
    required this.medianByDistance,
    required this.bySpeed,
    required this.byReplyTime,
    required this.medianReplyMs,
    required this.repeaters,
    required this.distanceM,
    required this.moving,
    required this.longestGap,
  });

  List<RepeaterStats> get named => [for (final r in repeaters) if (r.named) r];

  /// Repeaters whose short id fits none or several known ones.
  int get unnamedCount => repeaters.length - named.length;

  /// The repeaters measured in both directions, most measurements first.
  List<RepeaterStats> get measuredBothWays => [for (final r in named) if (r.bothWays.isNotEmpty) r]
    ..sort((a, b) {
      final c = b.bothWays.length.compareTo(a.bothWays.length);
      return c != 0 ? c : b.replies.compareTo(a.replies);
    });

  /// The named repeater heard directly from farthest away.
  RepeaterStats? get farthest {
    RepeaterStats? f;
    for (final r in named) {
      if (r.farthestM != null && (f == null || r.farthestM! > f.farthestM!)) f = r;
    }
    return f;
  }

  /// Middle and best of each ping's strongest direct reply.
  double? get medianSnr => medianOf([for (final s in sent) ?s.snr]);
  double? get bestSnr {
    double? b;
    for (final s in sent) {
      if (s.snr != null && (b == null || s.snr! > b)) b = s.snr;
    }
    return b;
  }

  /// [pings]: the drive's pings, with its unanswered nearby checks. [hidden]: from [hiddenPlaces], for the same pings in
  /// time order, when the result is shared. [from]/[to] keep one part of the drive and [onlyRepeater] one repeater (its
  /// id as in [RepeaterStats.id]); then a ping counts as answered only when that repeater replied. Hiding must be worked
  /// out on the whole drive, so [hidden] is applied before the cut. The edges are round numbers in the person's units
  /// (these defaults are miles and mph); the last group is open-ended. [checksIncomplete]: the drive kept only the
  /// checks that were answered, so checks are left out of every share.
  static DriveAnalysis compute({
    required List<DrivePing> pings,
    RepeaterLookup? lookup,
    int sf = 7,
    List<bool>? hidden,
    DateTime? from,
    DateTime? to,
    String? onlyRepeater,
    List<double> distanceEdgesM = mileMarksM,
    List<double> speedEdgesMps = const [0, 1, 6.7056, 13.4112, 20.1168],
    bool checksIncomplete = false,
  }) {
    final l = lookup ?? RepeaterLookup.empty;
    final whole = List.of(pings)..sort((a, b) => a.ts.compareTo(b.ts));
    assert(hidden == null || hidden.length == whole.length);
    final canon = canonicalHeardIds(heardIdsOf(whole), l);
    String idOf(String raw) => canon[raw.toLowerCase()] ?? raw.toLowerCase();
    final tagged = whole.any(isTagged);
    final only = onlyRepeater == null ? null : idOf(onlyRepeater);

    final kept = <(DrivePing, bool)>[
      for (final (i, p) in whole.indexed)
        if ((from == null || !p.ts.isBefore(from)) && (to == null || !p.ts.isAfter(to))) (p, hidden?[i] ?? false),
    ];

    final reps = <String, RepeaterStats>{};
    final sent = <SentPing>[];
    final byBand = List.filled(7, 0);
    final bins = <double, int>{};
    final points = <(double, double)>[];
    final speedAnswered = List.filled(speedEdgesMps.length, 0), speedSent = List.filled(speedEdgesMps.length, 0);
    final delays = <double>[];
    final byDelay = List.filled(replyTimeEdgesMs.length, 0);
    var flood = 0, floodOk = 0, check = 0, checkOk = 0;
    var along = 0.0, movingMs = 0;
    SentPing? lastAnswered;
    ReplyGap? gap;

    for (final (i, (p, hide)) in kept.indexed) {
      if (i > 0) {
        final a = kept[i - 1].$1;
        final d = haversineM(a.lat, a.lon, p.lat, p.lon), ms = p.ts.difference(a.ts).inMilliseconds;
        along += d;
        if (ms > 0 && ms < movingGapS * 1000 && d / (ms / 1000) > stoppedBelowMps) movingMs += ms;
      }

      // One reading per repeater and ping: a nearby check's answer can be listed as an echo and as the neighbor.
      final heard = <String, ({double? snr, double? rssi, bool direct})>{};
      void hear(String raw, double? snr, double? rssi, bool direct) {
        final id = idOf(raw);
        if (only != null && id != only) return;
        final old = heard[id];
        final better = old == null || (direct && !old.direct) || (direct == old.direct && (snr ?? -999) > (old.snr ?? -999));
        if (better) heard[id] = (snr: snr, rssi: rssi, direct: direct);
      }

      for (final e in p.echoes) {
        hear(e.repeater, e.snrDb, e.rssiDbm, (e.hops ?? 1) <= 1);
        if (e.delayMs != null && p.kind == PingKind.tx && (only == null || idOf(e.repeater) == only)) {
          delays.add(e.delayMs!.toDouble());
          var b = replyTimeEdgesMs.length - 1;
          while (b > 0 && e.delayMs! < replyTimeEdgesMs[b]) {
            b--;
          }
          byDelay[b]++;
        }
      }
      final n = p.neighbor;
      if (n != null) hear(n.repeater, n.localSnrDb, n.localRssiDbm, true);

      final isSent = p.kind == PingKind.tx;
      double? best;
      for (final MapEntry(key: id, value: h) in heard.entries) {
        final r = reps.putIfAbsent(id, () => RepeaterStats(id, l.resolve(id)));
        isSent ? r.replies++ : r.overheard++;
        if (!h.direct) continue;
        final snr = h.snr != null && h.snr!.isFinite ? h.snr : null;
        final away = hide ? null : r.match.distanceFrom(p.lat, p.lon);
        if (away != null) r.distancesM.add(away);
        if (!isSent) {
          if (snr != null) r.overheardSnr.add(snr);
          continue;
        }
        if (h.rssi != null && h.rssi!.isFinite) r.replyRssi.add(h.rssi!);
        if (snr == null) continue;
        r.replySnr.add(snr);
        if (best == null || snr > best) best = snr;
        final bin = (snr / snrBinDb).floorToDouble() * snrBinDb;
        bins[bin] = (bins[bin] ?? 0) + 1;
        if (away != null) points.add((away, snr));
      }
      if (n?.localSnrDb != null && n?.remoteSnrDb != null) reps[idOf(n!.repeater)]?.bothWays.add((n.localSnrDb!, n.remoteSnrDb!));
      if (!isSent) continue;

      final s = SentPing(
        ping: p,
        alongM: along,
        isCheck: isCheckPing(p, driveHasTags: tagged),
        answered: heard.isNotEmpty,
        snr: best,
        repeaters: heard.length,
        hidden: hide,
      );
      sent.add(s);
      final ok = s.answered ? 1 : 0;
      if (s.isCheck) {
        check++;
        checkOk += ok;
      } else {
        flood++;
        floodOk += ok;
      }
      final share = !(s.isCheck && checksIncomplete);
      if (share) byBand[s.bandFor(sf)]++;
      final v = p.speedMps;
      if (share && v != null && v.isFinite && v >= 0) {
        var b = speedEdgesMps.length - 1;
        while (b > 0 && v < speedEdgesMps[b]) {
          b--;
        }
        speedSent[b]++;
        speedAnswered[b] += ok;
      }
      if (s.answered) {
        final a = lastAnswered;
        if (a != null && (gap == null || p.ts.difference(a.ping.ts) > gap.duration)) gap = ReplyGap(a.ping.ts, p.ts, along - a.alongM);
        lastAnswered = s;
      }
    }

    return DriveAnalysis(
      sf: sf,
      sent: sent,
      all: checksIncomplete ? Answered(floodOk, flood) : Answered(floodOk + checkOk, flood + check),
      floods: Answered(floodOk, flood),
      checks: Answered(checkOk, check),
      byBand: byBand,
      snrBins: bins,
      snrByDistance: points,
      medianByDistance: [
        for (final (i, lo) in distanceEdgesM.indexed)
          () {
            final hi = i + 1 < distanceEdgesM.length ? distanceEdgesM[i + 1] : double.infinity;
            final v = [for (final (d, snr) in points) if (d >= lo && d < hi) snr];
            return v.length < 3 ? null : medianOf(v);
          }(),
      ],
      bySpeed: [for (var i = 0; i < speedEdgesMps.length; i++) Answered(speedAnswered[i], speedSent[i])],
      byReplyTime: byDelay,
      medianReplyMs: medianOf(delays),
      repeaters: reps.values.toList()
        ..sort((a, b) {
          final c = b.replies.compareTo(a.replies);
          if (c != 0) return c;
          final o = b.overheard.compareTo(a.overheard);
          return o != 0 ? o : a.id.compareTo(b.id);
        }),
      distanceM: along,
      moving: Duration(milliseconds: movingMs),
      longestGap: gap,
    );
  }
}

/// The reply rate of earlier drives taken together, and how many drives it is from.
///
/// Drives made before unanswered nearby checks were kept have none stored, so their rate would look better than it
/// was. When [withChecks] (this drive counts its unanswered checks) only drives that have some are compared.
({Answered rate, int drives}) earlierReplyRate(Iterable<({int answered, int pings, int unansweredChecks})> drives, {required bool withChecks}) {
  var ok = 0, sent = 0, n = 0;
  for (final d in drives) {
    if (withChecks && d.unansweredChecks == 0) continue;
    final s = d.pings + (withChecks ? d.unansweredChecks : 0);
    if (s == 0) continue;
    ok += d.answered;
    sent += s;
    n++;
  }
  return (rate: Answered(ok, sent), drives: n);
}
