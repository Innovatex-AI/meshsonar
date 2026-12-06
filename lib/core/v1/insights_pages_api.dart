// Five Analytics pages the app shows natively since build 88 (they were website pages in a web view):
//   GET /v1/insights/signal?window=     RF / Signal: SNR and RSSI spread, packets per hour, signal per packet type,
//                                        noise floor per observer
//   GET /v1/insights/nodes               Node counts: by status and role, busiest and best-heard nodes
//   GET /v1/insights/roles               Roles: nodes, active in 24 h and clock trouble per role
//   GET /v1/insights/rf-health           RF Health: noise and airtime at each observer
//   GET /v1/insights/clocks?limit=       Clock Health: nodes whose clocks are wrong, worst first
// Shapes: meshsonar-infra docs/planning/analyzer-api-contract.md section 8.6, checked against the live cmh server on
// 2026-12-06. Every field is optional: a missing one gives null or an empty list, never an exception or a made-up zero.
//
// Pure Dart: no Flutter imports.
import 'v1_client.dart';

export 'v1_client.dart' show V1Envelope, V1Error, V1NotLive;

String? _s(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _i(Object? v) => v is num && v.isFinite ? v.toInt() : null;
double? _d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
Map _m(Object? v) => v is Map ? v : const {};
List _l(Object? v) => v is List ? v : const [];
DateTime? _t(Object? v) => v is String ? DateTime.tryParse(v)?.toUtc() : null;

/// A node as the insights name it.
class InsightNode {
  final String key, name, role;
  const InsightNode(this.key, this.name, this.role);

  static InsightNode? tryParse(Object? j) {
    final m = _m(j);
    final k = _s(m['key']);
    if (k == null) return null;
    return InsightNode(k, _s(m['name']) ?? k.substring(0, k.length < 8 ? k.length : 8), _s(m['role']) ?? 'unknown');
  }
}

/// An observer's name (the server's `{id, name, kind, src}`).
String? _observerName(Object? j) {
  final m = _m(j);
  return _s(m['name']) ?? _s(m['id']);
}

class InsightStats {
  final double? min, max, mean, median;
  const InsightStats({this.min, this.max, this.mean, this.median});
  static InsightStats? tryParse(Object? j) {
    final m = _m(j);
    final s = InsightStats(min: _d(m['min']), max: _d(m['max']), mean: _d(m['mean']), median: _d(m['median']));
    return s.mean == null && s.median == null ? null : s;
  }
}

/// `{from, binWidth, counts}`: bin i covers [from + i*binWidth, from + (i+1)*binWidth).
class InsightHistogram {
  final double from, binWidth;
  final List<int> counts;
  const InsightHistogram(this.from, this.binWidth, this.counts);
  static InsightHistogram? tryParse(Object? j) {
    final m = _m(j);
    final from = _d(m['from']), w = _d(m['binWidth']);
    final c = [for (final x in _l(m['counts'])) _i(x) ?? 0];
    if (from == null || w == null || w <= 0 || c.isEmpty || c.every((x) => x == 0)) return null;
    return InsightHistogram(from, w, c);
  }

  int get total => counts.fold(0, (a, b) => a + b);

  /// The bins from the first to the last that hold anything (a histogram over -30..20 dB with data in -12..14 shows that).
  ({int first, int last}) get usedRange {
    var a = 0, b = counts.length - 1;
    while (a < b && counts[a] == 0) {
      a++;
    }
    while (b > a && counts[b] == 0) {
      b--;
    }
    return (first: a, last: b);
  }
}

List<(DateTime, double)> _series(Object? j) => [
      for (final p in _l(j))
        if (p is List && p.length >= 2 && _t(p[0]) != null && _d(p[1]) != null) (_t(p[0])!, _d(p[1])!),
    ];

class SignalInsights {
  final InsightStats? snr, rssi;
  final InsightHistogram? snrHistogram, rssiHistogram;

  /// (hour, packets), oldest first.
  final List<(DateTime, double)> perHour;

  /// (type, packets, mean SNR), most packets first.
  final List<({String type, int packets, double? snrMean})> byType;

  /// (observer, noise floor dBm per hour), oldest first.
  final List<({String observer, List<double> series})> noise;
  const SignalInsights({this.snr, this.rssi, this.snrHistogram, this.rssiHistogram, this.perHour = const [], this.byType = const [], this.noise = const []});

  static SignalInsights parse(Object? j) {
    final m = _m(j);
    final snr = _m(m['snr']), rssi = _m(m['rssi']);
    return SignalInsights(
      snr: InsightStats.tryParse(snr),
      rssi: InsightStats.tryParse(rssi),
      snrHistogram: InsightHistogram.tryParse(snr['histogram']),
      rssiHistogram: InsightHistogram.tryParse(rssi['histogram']),
      perHour: _series(m['packetsPerHour']),
      byType: [
        for (final e in _l(m['byType']))
          if (_s(_m(e)['type']) != null && _i(_m(e)['packets']) != null) (type: _s(_m(e)['type'])!, packets: _i(_m(e)['packets'])!, snrMean: _d(_m(e)['snrMean'])),
      ]..sort((a, b) => b.packets.compareTo(a.packets)),
      noise: [
        for (final e in _l(m['noiseFloor']))
          if (_observerName(_m(e)['observer']) != null)
            (observer: _observerName(_m(e)['observer'])!, series: [for (final p in _series(_m(e)['series'])) p.$2]),
      ],
    );
  }

  bool get isEmpty => snr == null && rssi == null && perHour.isEmpty && byType.isEmpty && noise.isEmpty;
}

class NodeRanked {
  final InsightNode node;
  final double? value;
  final DateTime? lastHeard;
  const NodeRanked(this.node, this.value, this.lastHeard);
}

class NodeCountInsights {
  final int? total;

  /// active, degraded, silent, unknown (as the server sends them).
  final Map<String, int> byStatus;

  /// repeater, room, sensor, companion, unknown.
  final Map<String, int> byRole;

  /// mostActive, bestSignal, mostObserved, recent.
  final Map<String, List<NodeRanked>> top;
  const NodeCountInsights({this.total, this.byStatus = const {}, this.byRole = const {}, this.top = const {}});

  static Map<String, int> _counts(Object? j) => {
        for (final e in _m(j).entries)
          if (e.key is String && _i(e.value) != null) e.key as String: _i(e.value)!,
      };

  static NodeCountInsights parse(Object? j) {
    final m = _m(j);
    return NodeCountInsights(
      total: _i(m['total']),
      byStatus: _counts(m['statusCounts']),
      byRole: _counts(m['roleCounts']),
      top: {
        for (final e in _m(m['top']).entries)
          if (e.key is String)
            e.key as String: [
              for (final r in _l(e.value))
                if (InsightNode.tryParse(_m(r)['node']) != null) NodeRanked(InsightNode.tryParse(_m(r)['node'])!, _d(_m(r)['value']), _t(_m(r)['lastHeardAt'])),
            ],
      },
    );
  }
}

class RoleRow {
  final String role;
  final int nodes;
  final int? active24h, clockBad;
  final double? share, medianSkewS;
  const RoleRow(this.role, this.nodes, {this.active24h, this.clockBad, this.share, this.medianSkewS});
}

class RoleInsights {
  final int? total;
  final List<RoleRow> roles;
  const RoleInsights({this.total, this.roles = const []});

  static RoleInsights parse(Object? j) {
    final m = _m(j);
    return RoleInsights(
      total: _i(m['total']),
      roles: [
        for (final e in _l(m['roles']))
          if (_s(_m(e)['role']) != null && _i(_m(e)['nodes']) != null)
            RoleRow(_s(_m(e)['role'])!, _i(_m(e)['nodes'])!,
                active24h: _i(_m(e)['active24h']), clockBad: _i(_m(e)['clockBad']), share: _d(_m(e)['share']), medianSkewS: _d(_m(e)['medianSkewS'])),
      ]..sort((a, b) => b.nodes.compareTo(a.nodes)),
    );
  }
}

class ObserverRf {
  final String observer;
  final double? nowDbm, meanDbm, maxDbm, txPct, rxPct;
  final int? batteryMv, samples;
  final List<double> spark;
  final DateTime? lastAt;
  final bool dutyCycleWarn;
  const ObserverRf(this.observer,
      {this.nowDbm, this.meanDbm, this.maxDbm, this.txPct, this.rxPct, this.batteryMv, this.samples, this.spark = const [], this.lastAt, this.dutyCycleWarn = false});
}

class RfHealthInsights {
  final List<ObserverRf> observers;

  /// Noise at or above [warningDbm] is raised, at or above [criticalDbm] is high.
  final double warningDbm, criticalDbm, dutyCycleWarnPct;
  const RfHealthInsights({this.observers = const [], this.warningDbm = -100, this.criticalDbm = -85, this.dutyCycleWarnPct = 10});

  static RfHealthInsights parse(Object? j) {
    final m = _m(j);
    final th = _m(m['thresholds']);
    final rows = [
      for (final e in _l(m['observers']))
        if (_observerName(_m(e)['observer']) != null)
          ObserverRf(
            _observerName(_m(e)['observer'])!,
            nowDbm: _d(_m(e)['nowDbm']),
            meanDbm: _d(_m(e)['meanDbm']),
            maxDbm: _d(_m(e)['maxDbm']),
            txPct: _d(_m(e)['airtimeTxPct1h']),
            rxPct: _d(_m(e)['airtimeRxPct1h']),
            batteryMv: _i(_m(e)['batteryMv']),
            samples: _i(_m(e)['samples']),
            spark: [for (final x in _l(_m(e)['spark'])) ?_d(x)],
            lastAt: _t(_m(e)['lastAt']),
            dutyCycleWarn: _m(e)['dutyCycleWarn'] == true,
          ),
    ]..sort((a, b) => (b.nowDbm ?? -999).compareTo(a.nowDbm ?? -999));
    return RfHealthInsights(
      observers: rows,
      warningDbm: _d(th['warningDbm']) ?? -100,
      criticalDbm: _d(th['criticalDbm']) ?? -85,
      dutyCycleWarnPct: _d(th['dutyCycleWarnPct']) ?? 10,
    );
  }

  /// 'high', 'raised' or 'ok' for a noise floor.
  String levelOf(double dbm) => dbm >= criticalDbm ? 'high' : (dbm >= warningDbm ? 'raised' : 'ok');
}

class ClockRow {
  final InsightNode node;
  final String severity;
  final double? skewS, driftSPerDay;
  final DateTime? lastAt;
  const ClockRow(this.node, this.severity, {this.skewS, this.driftSPerDay, this.lastAt});
}

class ClockInsights {
  /// ok, warning, critical, absurd, no_clock.
  final Map<String, int> counts;
  final List<ClockRow> nodes;
  const ClockInsights({this.counts = const {}, this.nodes = const []});

  static const severities = ['absurd', 'critical', 'warning'];

  static ClockInsights parse(Object? j) {
    final m = _m(j);
    return ClockInsights(
      counts: NodeCountInsights._counts(m['counts']),
      nodes: [
        for (final e in _l(m['nodes']))
          if (InsightNode.tryParse(_m(e)['node']) != null)
            ClockRow(InsightNode.tryParse(_m(e)['node'])!, _s(_m(e)['severity']) ?? 'unknown',
                skewS: _d(_m(e)['skewS']), driftSPerDay: _d(_m(e)['driftSPerDay']), lastAt: _t(_m(e)['lastAt'])),
      ],
    );
  }
}

/// "3 min fast", "2 h slow", "40 days fast". Positive skew = the node's clock is ahead.
String clockSkewText(double s) {
  final a = s.abs();
  final dir = s >= 0 ? 'fast' : 'slow';
  if (a < 60) return '${a.round()} s $dir';
  if (a < 3600) return '${(a / 60).round()} min $dir';
  if (a < 86400 * 2) return '${(a / 3600).round()} h $dir';
  if (a < 86400 * 365 * 2) return '${(a / 86400).round()} days $dir';
  return '${(a / (86400 * 365)).round()} years $dir';
}

/// Plain words for a clock severity.
String clockSeverityLabel(String s) => switch (s) {
      'absurd' => 'Clock not set',
      'critical' => 'Far off',
      'warning' => 'A little off',
      'ok' => 'Right',
      'no_clock' => 'No clock seen',
      _ => 'Not known',
    };

/// Readable packet type: "TXT_MSG" -> "Direct messages".
String packetTypeLabel(String t) => switch (t.toUpperCase()) {
      'ADVERT' => 'Announce',
      'GRP_TXT' => 'Channel messages',
      'TXT_MSG' => 'Direct messages',
      'REQ' => 'Requests',
      'RESPONSE' => 'Responses',
      'ANON_REQ' => 'Logins',
      'PATH' => 'Path returns',
      'ACK' => 'Acks',
      'TRACE' => 'Traces',
      'CONTROL' => 'Control',
      'GRP_DATA' => 'Channel data',
      'MULTIPART' => 'Multipart',
      'RAW_CUSTOM' => 'Custom',
      _ => t,
    };

class InsightsPagesApi {
  final V1Client v1;
  InsightsPagesApi(String baseUrl, {V1Client? client}) : v1 = client ?? V1Client(baseUrl);

  Future<V1Envelope<SignalInsights>> signal({String window = '24h'}) => v1.get('insights/signal', SignalInsights.parse, query: {'window': window});
  Future<V1Envelope<NodeCountInsights>> nodes() => v1.get('insights/nodes', NodeCountInsights.parse);
  Future<V1Envelope<RoleInsights>> roles() => v1.get('insights/roles', RoleInsights.parse);
  Future<V1Envelope<RfHealthInsights>> rfHealth() => v1.get('insights/rf-health', RfHealthInsights.parse);
  Future<V1Envelope<ClockInsights>> clocks({int limit = 100}) => v1.get('insights/clocks', ClockInsights.parse, query: {'limit': '$limit'});

  void close() => v1.close();
}

/// Replaced by widget tests.
InsightsPagesApi Function(String baseUrl) insightsPagesApiFactory = (b) => InsightsPagesApi(b);
