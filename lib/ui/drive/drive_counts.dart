// The drive's counts in words. A drive also records packets it only overheard (PingKind.rx, every drive listens all the time);
// those are not pings this phone sent, so "N of M pings heard" counts sent pings on both sides. Counting them made the line
// disagree with its own percentage ("26 of 40 pings heard (74%)").
import '../../app/app_state.dart';
import '../../core/drive_analysis.dart' show countedPings;
import '../../core/model.dart';

/// The newest ping this phone sent; on a listen-only drive the newest packet heard. [AppState.recentPings] is newest first.
DrivePing? newestDrivePing(AppState s) {
  for (final p in s.recentPings) {
    if (s.settings.discoveryMode || p.kind == PingKind.tx) return p;
  }
  return null;
}

/// "26 of 35 pings heard (74%)"; "12 packets heard" when nothing was sent; "No pings yet".
String driveRatioLine(AppState s) {
  final sent = s.txPingCount;
  if (sent > 0) return '${s.heardCount} of $sent pings heard (${s.heardPercent}%)';
  return s.pingCount == 0 ? 'No pings yet' : packetsHeard(s.pingCount);
}

/// "35 pings, 26 heard" for a finished drive.
String driveCountsLine(AppState s) {
  final sent = s.txPingCount;
  if (sent > 0) return '$sent ${sent == 1 ? 'ping' : 'pings'}, ${s.heardCount} heard';
  return s.pingCount == 0 ? 'No pings this drive' : packetsHeard(s.pingCount);
}

String packetsHeard(int n) => '$n ${n == 1 ? 'packet' : 'packets'} heard';

/// What a list of a drive's records holds: "3 pings, 2 packets heard". The same pings as [driveCountsLine], and what was only
/// overheard.
String pingsAndPackets(int sent, int overheard) {
  if (sent + overheard == 0) return 'No pings yet';
  return [if (sent > 0) '$sent ${sent == 1 ? 'ping' : 'pings'}', if (overheard > 0) packetsHeard(overheard)].join(', ');
}

String pingsAndPacketsOf(List<DrivePing> all) {
  return pingsAndPackets(countedPings(all).length, all.where((p) => p.kind == PingKind.rx).length);
}

String pingLogLine(AppState s) => pingsAndPackets(s.txPingCount, s.pingCount - s.txPingCount);
