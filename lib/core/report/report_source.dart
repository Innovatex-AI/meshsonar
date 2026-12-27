// Where the drive report gets its drive: the phone's own store, the server, or both. The phone has every ping, also
// without a connection. The server knows the names and places of the repeaters, the weather, the new map cells and the
// routes of the floods, so when it answers its names are used first and the app shows what the website shows. Pure Dart.
import '../api.dart';
import '../drive_context.dart';
import '../driver_account.dart';
import '../heard.dart';
import '../model.dart';
import 'report_model.dart';

/// At least this many pings make an earlier drive worth comparing with; the newest ten are used, as on the server.
const int earlierMinPings = 20, earlierDrives = 10;

/// The drives on this phone from before [startedAt], newest first.
List<EarlierDrive> earlierOnPhone(Iterable<SessionSummary> all, DateTime startedAt) {
  final before = [for (final s in all) if (s.session.startedAt.isBefore(startedAt) && s.txCount >= earlierMinPings && !s.session.isSimulated) s]
    ..sort((a, b) => b.session.startedAt.compareTo(a.session.startedAt));
  return [for (final s in before.take(earlierDrives)) (answered: s.heardCount, pings: s.txCount, unansweredChecks: s.noAnswerCount)];
}

/// The repeaters as the server resolved them for this drive, then the phone's own lists for ids it did not see.
class ServerNames extends RepeaterLookup {
  final RepeaterLookup _phone;
  final Map<String, RepeaterMatch> _known = {};
  ServerNames(ServerDriveDetail d, this._phone) : super(const []) {
    final places = <String, (double, double)>{
      for (final r in _maps(d.details?['repeaters']))
        if (r['key'] is String && r['lat'] is num && r['lon'] is num) (r['key'] as String).toLowerCase(): ((r['lat'] as num).toDouble(), (r['lon'] as num).toDouble()),
    };
    RepeaterRef ref(String key, String name) => RepeaterRef(key: key, name: name, lat: places[key]?.$1 ?? double.nan, lon: places[key]?.$2 ?? double.nan);
    for (final p in d.pings) {
      for (final e in p.echoes) {
        final id = e.repeaterId.toLowerCase(), key = e.key?.toLowerCase();
        if (key != null) {
          final r = ref(key, e.name ?? '');
          _known[id] = _known[key] = RepeaterMatch(id: id, ref: r, candidates: [r], source: RepeaterSource.cmat);
        } else if (e.either != null || e.ambiguous) {
          _known.putIfAbsent(id, () => RepeaterMatch(id: id, candidates: [for (final n in e.either ?? const ['', '']) ref('$id?$n', n)], source: RepeaterSource.cmat));
        } else {
          _known.putIfAbsent(id, () => RepeaterMatch(id: id));
        }
      }
    }
  }

  @override
  RepeaterMatch resolve(String id) => _known[id.toLowerCase()] ?? _phone.resolve(id);
}

Iterable<Map<String, dynamic>> _maps(Object? v) => v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()) : const [];

DrivePing pingFromServer(ServerPing p) => DrivePing(
      id: p.id,
      ts: p.at,
      lat: p.lat,
      lon: p.lon,
      gpsAccuracyM: p.accuracyM,
      speedMps: p.speedMps,
      kind: p.kind == 'rx' ? PingKind.rx : PingKind.tx,
      noiseFloorDbm: p.noiseDbm,
      noAnswer: p.kind == 'noans',
      // the server only says that it was a flood; the tag itself is not needed
      wireTag: p.flood ? 'flood' : null,
      echoes: [for (final e in p.echoes) Echo(repeater: e.repeaterId.toLowerCase(), snrDb: e.snr, rssiDbm: e.rssi, hops: e.hops, delayMs: e.delayMs)],
      neighbor: p.bothWays == null ? null : Neighbor(repeater: p.bothWays!.repeaterId.toLowerCase(), localSnrDb: p.bothWays!.localSnr, remoteSnrDb: p.bothWays!.remoteSnr),
    );

/// The report's drive. [local] is the phone's own record, null for a drive that is only on the server.
ReportData reportDataOf({
  required RepeaterLookup lookup,
  ({DriveSession session, List<DrivePing> pings, Map<String, double> altM, List<DriveSample> samples, SessionContext? context, List<EarlierDrive> earlier})? local,
  ServerDriveDetail? server,
  DriveRoutes? routes,
  List<WeatherSnapshot> weather = const [],
}) {
  assert(local != null || server != null);
  final d = server?.details, s = local?.session;
  Map<String, dynamic> part(String k) => d?[k] is Map ? (d![k] as Map).cast<String, dynamic>() : const {};
  String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
  double? number(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
  T? tryIt<T>(T Function() f) {
    try {
      return f();
    } catch (_) {
      return null;
    }
  }

  final companion = part('companion');
  final fromServer = [
    for (final w in _maps(d?['weather']))
      if (DateTime.tryParse('${w['at']}') case final at?) WeatherSnapshot(at: at.toUtc(), temperatureC: number(w['temperatureC']), humidityPct: number(w['humidityPct']), windMs: number(w['windMs'])),
  ];
  return ReportData(
    startedAt: s?.startedAt ?? server!.drive.startedAt,
    pings: local?.pings ?? [for (final p in server!.pings) pingFromServer(p)],
    altM: local?.altM ?? {for (final p in server!.pings) if (p.altM != null) p.id: p.altM!},
    lookup: server == null || d == null ? lookup : ServerNames(server, lookup),
    radio: s?.radio ?? tryIt(() => Radio.fromJson(part('radio'))) ?? const Radio(),
    antenna: s?.antenna ?? tryIt(() => Antenna.fromJson(part('antenna'))) ?? const Antenna(),
    app: text(d?['app']),
    companionName: s?.companion.name ?? text(companion['name']),
    companionModel: local?.context?.companionExt?.model ?? text(companion['model']),
    companionFirmware: s?.companion.firmware ?? text(companion['firmware']),
    earlier: d?['earlier'] is List
        ? [
            for (final e in _maps(d!['earlier']))
              if (e['answered'] is int && e['pings'] is int && e['unansweredChecks'] is int) (answered: e['answered'] as int, pings: e['pings'] as int, unansweredChecks: e['unansweredChecks'] as int),
          ]
        : local?.earlier ?? const [],
    newCells: d?['newCells'] is int ? d!['newCells'] as int : null,
    samples: local != null && local.samples.isNotEmpty ? local.samples : [for (final x in _maps(d?['samples'])) ?tryIt(() => DriveSample.fromJson({...x, 'ts': x['at']}))],
    weather: fromServer.isNotEmpty ? fromServer : weather,
    routes: routes,
  );
}
