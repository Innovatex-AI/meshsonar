// The uplink of an observer build, read from its command line replies by the admin session. Pure Dart.

class ObserverSlot {
  final int number;
  final String name;

  /// The state in brackets, e.g. `ok`.
  final String state;
  const ObserverSlot(this.number, this.name, this.state);
  bool get ok => state == 'ok';
}

class ObserverStatus {
  final List<ObserverSlot> slots;
  final int queueLen;
  final int queueMax;
  final int drops;
  final int failed;
  final bool? ntpOk;
  final int disconnects;

  const ObserverStatus(this.slots, {this.queueLen = 0, this.queueMax = 50, this.drops = 0, this.failed = 0, this.ntpOk, this.disconnects = 0});

  /// Builds from the raw replies of [RepeaterAdminSession.readObserverRaw]. Measured formats:
  /// `msgs: on, 1: analyzer-us (ok), 2: meshmapper (ok), 5: custom (ok), q:1`,
  /// `Free=134020 Max=120820 q:1/50 Outbox=0 drops=0/0 | s1=963/0 ...`, `mqtt1: ok, dc:76, first_disc:148510s, no errors`.
  static ObserverStatus parse(Map<String, String> raw) {
    final slots = <ObserverSlot>[];
    final st = raw['get mqtt.status'] ?? '';
    for (final m in RegExp(r'(\d):\s*([^,()]+?)\s*\(([^)]*)\)').allMatches(st)) {
      slots.add(ObserverSlot(int.parse(m[1]!), m[2]!.trim(), m[3]!.trim()));
    }
    final stats = raw['get mqtt.stats'] ?? '';
    final q = RegExp(r'q:(\d+)/(\d+)').firstMatch(stats);
    final d = RegExp(r'drops=(\d+)/(\d+)').firstMatch(stats);
    var dc = 0;
    for (var i = 1; i <= 6; i++) {
      final m = RegExp(r'dc:(\d+)').firstMatch(raw['get mqtt$i.diag'] ?? '');
      if (m != null) dc += int.parse(m[1]!);
    }
    final ntp = raw['get mqtt.ntp.diag'];
    bool? ntpOk;
    if (ntp != null && ntp.trim().isNotEmpty) {
      final lines = ntp.split('\n').where((l) => l.trim().isNotEmpty);
      ntpOk = lines.any((l) => l.trim().endsWith(' ok'));
    }
    return ObserverStatus(slots,
        queueLen: q == null ? 0 : int.parse(q[1]!),
        queueMax: q == null ? 50 : int.parse(q[2]!),
        drops: d == null ? 0 : int.parse(d[1]!),
        failed: d == null ? 0 : int.parse(d[2]!),
        ntpOk: ntpOk,
        disconnects: dc);
  }
}
