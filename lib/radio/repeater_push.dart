// Stats push: a repeater with MeshSonar's stats push sends its own signed stats over LoRa, and observers pass them on. Its settings as the
// repeater reports them (`get push`) and the commands that change them. The same words as the website (repeater-usb/commands.ts) and the
// firmware (meshsonar-firmware, repeater-push/StatsPush.cpp). Pure Dart.

enum PushRoute {
  zero('Direct to whoever hears it'),
  path('Through chosen repeaters'),
  flood('Flood, once a day at most');

  final String label;
  const PushRoute(this.label);
}

/// What can be sent: the firmware's word, its name, and what is in it.
const List<(String, String, String)> pushFields = [
  ('basic', 'Basics', 'Battery, temperature, uptime, noise, packet counts, firmware'),
  ('link', 'Link quality', 'Signal, airtime, errors, flood and direct counts'),
  ('neighbors', 'Neighbors', 'Repeaters it hears, with signal'),
  ('radio', 'Radio settings', 'Frequency, bandwidth, spreading factor, power'),
  ('regions', 'Regions', 'Regions it forwards'),
  ('sensors', 'Sensors', 'Anything attached: temperature, humidity and so on'),
  ('gps', 'GPS status', 'Whether it has a fix. Never the position'),
  ('memory', 'Memory', 'Free memory and storage'),
  ('wifi', 'Wi-Fi signal', 'Strength only, never the name'),
];

/// The usual choices: minutes between reports, hours between the neighbor, radio and region parts.
const List<int> pushIntervals = [180, 360, 720, 1440];
const List<int> pushSlowHours = [6, 12, 24, 72];

String pushMinutesText(int m) => m % 60 != 0 ? '$m minutes' : (m == 60 ? '1 hour' : '${m ~/ 60} hours');
String pushHoursText(int h) => h == 1 ? '1 hour' : (h >= 48 && h % 24 == 0 ? '${h ~/ 24} days' : '$h hours');

class PushSettings {
  final bool on, alerts;
  final int intervalMinutes, slowHours;
  final PushRoute route;
  final Set<String> fields;
  const PushSettings({required this.on, required this.alerts, required this.intervalMinutes, required this.slowHours, required this.route, required this.fields});

  PushSettings copyWith({bool? on, bool? alerts, int? intervalMinutes, int? slowHours, PushRoute? route, Set<String>? fields}) => PushSettings(
      on: on ?? this.on,
      alerts: alerts ?? this.alerts,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      slowHours: slowHours ?? this.slowHours,
      route: route ?? this.route,
      fields: fields ?? this.fields);

  static final _line = RegExp(r'(on|off) (\d+)m slow (\d+)h alerts (on|off) path (zero|path|flood): ?([a-z,]*)');

  /// The answer to `get push`, which every push command also gives: "on 360m slow 24h alerts on path zero: basic,link".
  static PushSettings? parse(String reply) {
    final m = _line.firstMatch(reply);
    if (m == null) return null;
    return PushSettings(
        on: m[1] == 'on',
        intervalMinutes: int.parse(m[2]!),
        slowHours: int.parse(m[3]!),
        alerts: m[4] == 'on',
        route: PushRoute.values.byName(m[5]!),
        fields: {for (final f in m[6]!.split(',')) if (f.isNotEmpty) f});
  }

  /// The commands that take a repeater from this to [next], the switch last. It does not report which repeaters a path goes through, so
  /// [hops] is sent only when typed.
  List<String> changesTo(PushSettings next, {String hops = ''}) {
    final path = hops.replaceAll(' ', '').toLowerCase();
    final names = [for (final f in pushFields) if (next.fields.contains(f.$1)) f.$1];
    final sendOn = next.on && names.isNotEmpty;
    return [
      if (names.isNotEmpty && (names.length != fields.length || !fields.containsAll(names))) 'set push.fields ${names.join(',')}',
      if (next.intervalMinutes != intervalMinutes) 'set push.interval ${next.intervalMinutes % 60 == 0 ? next.intervalMinutes ~/ 60 : '${next.intervalMinutes}m'}',
      if (next.slowHours != slowHours) 'set push.neighbors ${next.slowHours}',
      if (next.alerts != alerts) 'set push.alerts ${next.alerts ? 'on' : 'off'}',
      if (next.route == PushRoute.path) ...[if (path.isNotEmpty) 'set push.path $path'] else if (next.route != route) 'set push.path ${next.route.name}',
      if (sendOn != on) sendOn ? 'push on' : 'push off',
    ];
  }

  /// Why this cannot be saved, or null. [from] is what the repeater has.
  String? problem(PushSettings from, String hops) {
    if (route != PushRoute.path) return null;
    final t = hops.replaceAll(' ', '').toLowerCase();
    if (t.isEmpty) return from.route == PushRoute.path ? null : 'Type the repeater IDs it goes through.';
    final ids = t.split(',');
    final ok = ids.length <= 3 && RegExp(r'^([0-9a-f]{2}){1,3}$').hasMatch(ids.first) && ids.every((i) => i.length == ids.first.length && RegExp(r'^[0-9a-f]+$').hasMatch(i));
    return ok ? null : 'Up to 3 repeater IDs of the same length, like a1b2,c3d4.';
  }
}
