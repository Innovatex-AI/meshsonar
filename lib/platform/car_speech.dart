// What Siri says for MeshSonar's hands-free commands (build 104, CarPlay flagship): short sentences that read well aloud,
// no symbols, units spelled out. Pure functions so the words are tested (test/platform/car_speech_test.dart); the
// iPhone asks for them over the messaging channel (lib/platform/car_messaging.dart `speak`).
import '../alerts/launch_reconnect.dart' show AskedConnect;
import '../app/connect_errors.dart' show ConnectProblem;
import '../core/model.dart';

/// "2.3 mi" -> "2.3 miles", "850 m" -> "850 meters", "1 mi" -> "1 mile".
String spokenDistance(String shown) {
  final m = RegExp(r'^([\d.,]+)\s*(mi|km|m|ft)$').firstMatch(shown.trim());
  if (m == null) return shown;
  final n = m.group(1)!;
  final one = n == '1' || n == '1.0';
  final unit = switch (m.group(2)) {
    'mi' => one ? 'mile' : 'miles',
    'km' => one ? 'kilometer' : 'kilometers',
    'm' => one ? 'meter' : 'meters',
    _ => one ? 'foot' : 'feet',
  };
  return '$n $unit';
}

/// "NE" -> "northeast".
String spokenCompass(String c) => const {
      'N': 'north',
      'NE': 'northeast',
      'E': 'east',
      'SE': 'southeast',
      'S': 'south',
      'SW': 'southwest',
      'W': 'west',
      'NW': 'northwest',
    }[c] ??
    c;

String _plural(int n, String one, [String? many]) => n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';

/// "How are my repeaters": rows as the car's Repeaters tab gets them ({name, status, word, lastTsMs}), worst first.
/// [clock] formats a time ("6:10 PM", or "yesterday 6:10 PM").
String repeatersSpeech(List<Map<String, Object?>>? rows, {required String Function(DateTime) clock}) {
  if (rows == null) return "I couldn't load your repeaters. Check the phone's connection.";
  if (rows.isEmpty) return "You haven't added any repeaters yet. Star or claim them in My repeaters on the phone.";
  final quiet = rows.where((r) => r['status'] == 'quiet').toList();
  final weak = rows.where((r) => r['status'] == 'weak').toList();
  final ok = rows.where((r) => r['status'] == 'ok').length;
  if (quiet.isEmpty && weak.isEmpty && ok == rows.length) {
    return rows.length == 1 ? 'Your repeater ${rows.first['name']} is OK.' : 'All ${rows.length} of your repeaters are OK.';
  }
  final parts = <String>[];
  for (final r in quiet.take(2)) {
    final at = r['lastTsMs'];
    parts.add(at is int
        ? '${r['name']} has been quiet since ${clock(DateTime.fromMillisecondsSinceEpoch(at))}.'
        : '${r['name']} is quiet.');
  }
  if (quiet.length > 2) parts.add('${_plural(quiet.length - 2, 'other')} ${quiet.length - 2 == 1 ? 'is' : 'are'} quiet too.');
  for (final r in weak.take(2)) {
    parts.add('${r['name']} is weak.');
  }
  if (weak.length > 2) parts.add('${_plural(weak.length - 2, 'other')} ${weak.length - 2 == 1 ? 'is' : 'are'} weak.');
  if (ok > 0) parts.add(ok == 1 ? '1 other is OK.' : '$ok others are OK.');
  return parts.join(' ');
}

/// "What's the range tonight": the car's Conditions map (carConditions plus state).
String conditionsSpeech(Map<String, Object?> m, {required String Function(DateTime) clock}) {
  switch (m['state']) {
    case 'nofix':
      return "I don't know where you are yet. Open MeshSonar once so it can find you.";
    case 'none':
      return "MeshSonar doesn't have radio conditions for this area yet.";
    case 'failed':
      return "I couldn't load the radio conditions. Check the phone's connection.";
    case 'loading':
      return 'Still loading the radio conditions. Ask again in a moment.';
  }
  final word = m['word'] as String? ?? 'Normal range';
  final score = m['score'];
  final parts = <String>['$word right now${score is int ? ', $score out of 10' : ''}.'];
  final pct = m['extraRangePct'];
  if (pct is int && pct >= 5) parts.add('Signals carry about $pct percent farther than usual.');
  if (m['ducting915'] == true) {
    parts.add('A duct may carry signals much farther tonight.');
  } else if (m['ductPossible'] == true) {
    // Site wording (nowSentence): the average bend can be normal while one thin layer bends sharply.
    parts.add('On average signals bend about normally, but one thin layer is bending them sharply, so a duct may form.');
  }
  final best = m['bestWord'], at = m['bestAtMs'];
  if (best is String && at is int) parts.add('$best expected around ${clock(DateTime.fromMillisecondsSinceEpoch(at))}.');
  return parts.join(' ');
}

/// "Take me to a spot that needs coverage": the nearest Drive here row (carGapRows), or why there is none.
String gapSpeech(Map<String, Object?>? row, {String state = 'ok'}) {
  if (row == null) {
    return switch (state) {
      'nofix' => "I don't know where you are yet. Open MeshSonar once so it can find you.",
      'failed' => "I couldn't load the coverage map. Check the phone's connection.",
      'loading' => 'Still loading the coverage near you. Ask again in a moment.',
      'elsewhere' => 'The app shows another region. Choose the one you are in on the iPhone first.',
      _ => 'Every place near you has been driven and answered. Nothing to map nearby.',
    };
  }
  final title = row['title'] as String? ?? '';
  // "Silent spot · 2.3 mi NE" -> "Silent spot, 2.3 miles northeast"
  final m = RegExp(r'^(.*) · (.+) ([NESW]{1,2})$').firstMatch(title);
  final what = m == null ? title : '${m.group(1)}, ${spokenDistance(m.group(2)!)} ${spokenCompass(m.group(3)!)}';
  return '$what. Opening directions.';
}

/// After "Send a ping": who heard it. [names] maps a repeater key (lower case) to its name; an echo carries a key or a
/// whole-byte prefix of one.
String pingSpeech(DrivePing? p, Map<String, String> names) {
  if (p == null) return "The ping didn't go out. Check the radio.";
  final heard = <String, double?>{};
  for (final e in p.echoes) {
    final k = e.repeater.toLowerCase();
    if (k.isEmpty) continue;
    final was = heard[k];
    final snr = e.snrDb;
    if (!heard.containsKey(k) || (snr != null && (was == null || snr > was))) heard[k] = snr;
  }
  if (heard.isEmpty) return 'Ping sent. No repeater heard it here.';
  String nameOf(String k) {
    for (final e in names.entries) {
      if (e.key.startsWith(k) && e.value.trim().isNotEmpty) return e.value.trim();
    }
    return 'an unnamed repeater';
  }

  final best = heard.entries.reduce((a, b) => (b.value ?? -999) > (a.value ?? -999) ? b : a);
  if (heard.length == 1) return 'Heard by ${nameOf(best.key)}.';
  return 'Heard by ${heard.length} repeaters, best ${nameOf(best.key)}.';
}

/// After "Stop drive": what the drive did.
String driveSummarySpeech({required int minutes, required int pings, required int heard}) {
  if (pings == 0) return 'Drive stopped. No pings went out, so nothing was saved to the map.';
  final pct = (heard * 100 / pings).round();
  final time = minutes < 60 ? _plural(minutes, 'minute') : '${_plural(minutes ~/ 60, 'hour')} ${_plural(minutes % 60, 'minute')}';
  return 'Drive saved. $time, ${_plural(pings, 'ping')}, $pct percent heard by a repeater.';
}

/// The car's answer to Connect, when no radio is connected: what is really the matter, short enough for two seconds.
/// [why] is the phone's own Bluetooth problem in words.
String carConnectWords(AskedConnect got, {String? radio, ConnectProblem? problem, String? why}) {
  final name = radio ?? 'Your radio';
  return switch (got) {
    AskedConnect.noRadio => 'Connect your radio on the iPhone once first.',
    AskedConnect.stillTrying || AskedConnect.connected => 'Still looking for ${radio ?? 'your radio'}. It connects when it answers.',
    AskedConnect.noAnswer => switch (problem) {
        ConnectProblem.phone when why != null => why,
        ConnectProblem.pairing => '$name: the Bluetooth pairing failed. Connect on the iPhone.',
        ConnectProblem.notCompanion => '$name does not run companion firmware.',
        _ => '$name did not answer. Check it is on and nearby.',
      },
  };
}
