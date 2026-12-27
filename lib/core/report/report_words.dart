// The report's numbers, tiles, sentences and lists of facts as words, in the person's units and clock. The screens, the
// picture and the PDF print the same ones; the website has them in src/components/me/drive-report/fmt.ts and figures.ts
// (meshcore-insights). A number we don't have is "–". Pure Dart.
import 'dart:math' as math;

import '../api.dart' show openMeteoCredit;
import '../drive_analysis.dart';
import '../drive_context.dart' show DriveSample, SampleSource;
import '../time_format.dart' as tf;
import '../units.dart';
import 'report_model.dart';

const String none = '–';

String intText(num n) {
  final s = n.round().abs().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  return n.round() < 0 ? '−$s' : s;
}

String plural(num n, String one, [String? many]) => '${intText(n)} ${n == 1 ? one : many ?? (one.endsWith('x') ? '${one}es' : '${one}s')}';

/// "+7.5", "−3.0": an SNR always has its sign.
String snrText(double? v) => v == null ? none : '${v < 0 ? '−' : '+'}${v.abs().toStringAsFixed(1)}';
String dbmText(double? v) => v == null ? none : v.toStringAsFixed(0).replaceFirst('-', '−');
int pct(num n, num of) => of == 0 ? 0 : (100 * n / of).round();

/// "0.5", "2": without a zero at the end.
String trimmed(double v, [int places = 1]) {
  var s = v.toStringAsFixed(places);
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s;
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// Nearer than this a distance is in feet or meters.
const double closeByM = 160;

/// Numbers and times in the person's units and clock.
class ReportFmt {
  final Units units;
  const ReportFmt(this.units);

  String get unit => units.longDistanceUnit;
  String get unitLong => units.distanceImperial ? 'Miles' : 'Kilometers';
  String get speedUnit => units.speedUnit;
  String get heightUnit => units.heightUnit;
  String get heightLong => units.heightImperial ? 'feet' : 'meters';
  double toUnit(double m) => m / units.metresPerLongUnit;
  double fromUnit(double v) => v * units.metresPerLongUnit;

  /// "7.4", without its unit.
  String far(double? m) => m == null ? none : toUnit(m).toStringAsFixed(1);

  /// "7.4 mi"; close by "120 ft".
  String dist(double? m) => m == null
      ? none
      : m < closeByM
          ? (units.distanceImperial ? '${(metresToFeet(m) / 10).round() * 10} ft' : '${(m / 5).round() * 5} m')
          : '${far(m)} $unit';
  /// [dist] as a tile shows it: the figure and its unit apart.
  ({String value, String unit}) distTile(double? m) {
    final [value, ...unit] = dist(m).split(' ');
    return (value: value, unit: unit.join());
  }

  String short(double m) => units.distanceImperial ? '${intText(metresToFeet(m))} ft' : '${intText(m)} m';
  double speed(double mps) => units.speedValue(mps);
  double height(double m) => units.heightValue(m);
  String speedText(double? mps) => mps == null ? none : '${speed(mps).round()} $speedUnit';
  String heightText(double? m) => m == null ? none : '${intText(height(m))} $heightUnit';
  int temp(double c) => units.temperatureValue(c).round();
  String get tempUnit => units.temperatureUnit;
  String time(DateTime t) => tf.timeOfDay(t, showZone: false);
  String date(DateTime t) {
    final w = tf.wallClock(t);
    return '${_months[w.month - 1]} ${w.day}';
  }

  String dateYear(DateTime t) => '${date(t)}, ${tf.wallClock(t).year}';
  String day(DateTime t) => '${_days[tf.wallClock(t).weekday - 1]}, ${date(t)}';
  String when(ReportModel m) => '${time(m.start)} to ${time(m.end)}';
}

/// What this drive is compared with.
enum Compare { several, last, none }

typedef Tile = ({String label, String value, String unit, List<String> lines});
typedef Fact = (String, String);

/// The earlier drives this one can be compared with: only those that kept the checks nobody answered, because the others
/// look better than they were.
List<EarlierDrive> comparable(ReportModel m, ReportData d) => m.checksIncomplete ? const [] : [for (final e in d.earlier) if (e.unansweredChecks > 0) e];

String? compareText(ReportModel m, ReportData d, Compare c) {
  final all = comparable(m, d), use = switch (c) { Compare.none => const <EarlierDrive>[], Compare.last => all.take(1).toList(), Compare.several => all };
  if (use.isEmpty) return null;
  final r = earlierReplyRate(use, withChecks: true).rate;
  return '${use.length == 1 ? 'Last drive' : 'Last ${use.length} drives'} ${r.percent}%';
}

List<Tile> reportTiles(ReportModel m, ReportData d, ReportFmt f, Compare compare, {bool withNewCells = true}) {
  final a = m.analysis, c = compareText(m, d, compare), far = a.farthest, noise = m.noise;
  return [
    (
      label: 'Pings answered',
      value: a.all.sent > 0 ? '${a.all.percent}' : none,
      unit: a.all.sent > 0 ? '%' : '',
      lines: [
        m.checksIncomplete ? (a.all.sent > 0 ? '${intText(a.all.answered)} of ${plural(a.all.sent, 'flood')}' : 'Missed checks not kept') : '${intText(a.all.answered)} of ${intText(a.all.sent)}',
        ?c,
      ],
    ),
    (label: 'Repeaters', value: intText(m.named.length), unit: '', lines: [if (m.alsoHeardYou > 0) '${intText(m.alsoHeardYou)} also heard you', if (m.unnamed > 0) '${intText(m.unnamed)} more by short ID only']),
    (label: 'Signal', value: snrText(a.medianSnr), unit: a.medianSnr == null ? '' : 'dB', lines: a.medianSnr == null ? const ['No direct reply'] : ['Best ${snrText(a.bestSnr)} dB', 'Median of best replies']),
    (label: 'Farthest', value: f.distTile(far?.farthestM).value, unit: f.distTile(far?.farthestM).unit, lines: far == null ? const ['No known position'] : [far.label, 'Heard direct']),
    if (noise != null) (label: 'Noise floor', value: dbmText(noise.median), unit: 'dBm', lines: ['${dbmText(noise.low)} to ${dbmText(noise.high)}', plural(noise.n, 'reading')]),
    (label: 'Distance', value: f.distTile(a.distanceM).value, unit: f.distTile(a.distanceM).unit, lines: ['${intText(a.moving.inSeconds / 60)} min moving', if (withNewCells && (d.newCells ?? 0) > 0) plural(d.newCells!, 'new map cell')]),
  ];
}

String? gapText(ReportModel m, ReportFmt f) {
  final g = m.analysis.longestGap;
  if (g == null || g.duration.inSeconds < 60) return null;
  return 'Longest stretch without a reply: ${g.meters < closeByM ? f.dist(g.meters) : '${f.far(g.meters)} ${f.units.distanceImperial ? 'miles' : 'km'}'}, ${plural((g.duration.inSeconds / 60).round(), 'minute')}, from ${f.time(g.from)}.';
}

/// Under "Along the drive".
String alongText(ReportModel m, ReportFmt f) => [?gapText(m, f), if (m.analysis.byBand[0] > 0) 'Ticks at the bottom of Signal are pings with no reply.'].join(' ');
String replyTimeText(ReportModel m) => m.analysis.medianReplyMs == null ? '' : 'Median ${(m.analysis.medianReplyMs! / 1000).toStringAsFixed(1)} s for floods.';
/// [phone]: for the short list of a phone, whose rows open a page.
String repeatersText(ReportModel m, {bool phone = false}) =>
    '${intText(m.named.length)} heard by name. ${phone ? 'SNR is of replies. Tap one for its own page.' : 'Orange is replies to your pings, blue is other packets overheard. SNR and RSSI are medians.'}'
    '${m.unnamed > 0 ? ' ${intText(m.unnamed)} more could not be told apart by their short ID.' : ''}';
const String incompleteText = 'A drive this old did not keep the nearby checks nobody answered, so every share here counts floods only.';
const String typesText = 'Floods go through the whole mesh. Nearby checks ask only the repeaters in range. Overheard is other traffic your radio picked up.';
const String overheardText = 'Overheard keeps the best reading per repeater every 25 meters or 30 seconds, so time parked adds many. It was not asked for, so it has no answered rate.';
const String mapsText = 'A line runs from the repeater to every hexagon where you heard it. Color is the median signal there.';

/// Under the repeater maps: what the figure on each card is.
const String cardsText = '$mapsText The dB figure is the median of its replies.';
const String sharedIdText = 'Two repeaters share this ID, so there is no position to draw lines from. The hexagons show where you heard it.';
const String noPlaceText = 'Its position is not known, so there are no lines to draw. The hexagons show where you heard it.';
const String bothWaysText = 'Median SNR of nearby checks, which measure both ends.';
String mapText(ReportRepeater r) => r.position != null ? mapsText : (r.named || !r.known ? noPlaceText : sharedIdText);
String hiddenText(ReportRepeater r) =>
    r.hiddenReadings > 0 ? '${intText(r.hiddenReadings)} of the ${plural(r.readings.length + r.hiddenReadings, 'time')} were at hidden places, so they are left out here.' : '';
String routesText(RouteFigures r) =>
    'Where your ${plural(r.floods.length, 'flood')} went, from what your phone${r.rodeAlong ? ', your radio' : ''} and ${plural(r.observers.length, 'observer')} received.';
String floodText(FloodView x) {
  final got = x.observers.isNotEmpty ? '${plural(x.observers.length, 'observer')} received it' : (x.routes.isNotEmpty ? 'only a repeat nearby was heard' : 'no repeat was recorded');
  return x.answered ? 'Your phone heard a reply and $got.' : 'Your phone heard nothing back${x.observers.isNotEmpty ? ', but' : ' and'} $got.';
}

/// One row of the ping types table. [short]: also on the card of the main report.
typedef TypeRow = ({String label, bool short, List<({String text, String? dim})> cells});
List<TypeRow> typeRows(List<TypeFigures> types, ReportFmt f) {
  TypeRow row(String label, ({String text, String? dim}) Function(TypeFigures t) get, {bool short = false}) => (label: label, short: short, cells: [for (final t in types) get(t)]);
  ({String text, String? dim}) only(String s) => (text: s, dim: null);
  return [
    row('Sent', (t) => only(t.answered == null ? none : intText(t.sent)), short: true),
    row('Answered', (t) => (t.answered?.sent ?? 0) == 0 ? only(none) : (text: intText(t.answered!.answered), dim: '${t.answered!.percent}%'), short: true),
    row('Readings', (t) => only(intText(t.readings))),
    row('Repeaters', (t) => only(intText(t.repeaters)), short: true),
    row('Median SNR', (t) => only(snrText(t.medianSnr)), short: true),
    row('Weakest SNR', (t) => only(snrText(t.weakestSnr))),
    row('It heard you', (t) => only(snrText(t.itHeardYou))),
    // one unit in the label; when one is close by, each figure has its own
    if (types.any((t) => (t.farthestM ?? closeByM) < closeByM)) row('Farthest', (t) => only(f.dist(t.farthestM))) else row('Farthest, ${f.unit}', (t) => only(f.far(t.farthestM))),
    row('Hexagons', (t) => only(intText(t.hexagons)), short: true),
    row('Repeaters only here', (t) => only(intText(t.repeatersOnlyHere))),
    row('Hexagons only here', (t) => only(intText(t.hexagonsOnlyHere))),
  ];
}

String typeHead(TypeFigures t) => t.kind == ReadingKind.check ? 'Checks' : t.label;

List<Fact> routeFacts(RouteFigures r, ReportFmt f) => [
      ('Different routes', intText(r.different)),
      if (r.perReached != null) ('Routes per flood that reached', '${trimmed(r.perReached!)} median'),
      ('Most repeaters in a row', intText(r.mostInARow)),
      ('Farthest repeater reached', r.farthest == null ? none : f.dist(r.farthest!.m)),
      ('Repeaters that passed it on', r.namedRepeaters == r.repeaters ? intText(r.repeaters) : '${intText(r.repeaters)}, ${intText(r.namedRepeaters)} by name'),
      ('Reached with no reply to you', plural(r.reachedSilently, 'flood')),
    ];

List<Tile> repeaterTiles(ReportRepeater r, ReportFmt f) {
  final s = r.stats, all = r.readings.length + r.hiddenReadings, good = r.hexes.where((h) => h.band == 4 || h.band == 5).length;
  final clock = r.readings.isEmpty ? const [none] : f.time(r.readings.first.t).split(' ');
  return [
    (
      label: 'Replies',
      value: intText(r.replies),
      unit: '',
      lines: ['plus ${intText(r.overheard)} overheard', r.relayedReplies > 0 ? '${plural(r.relayedReplies, 'reply', 'replies')} ${r.relayedReplies == 1 ? 'was' : 'were'} relayed' : 'All heard direct'],
    ),
    s.medianReplySnr != null
        ? (label: 'Signal', value: snrText(s.medianReplySnr), unit: 'dB', lines: ['Best ${snrText(s.bestReplySnr)} dB', 'RSSI ${dbmText(s.medianReplyRssi)} dBm'])
        : (label: 'Signal', value: snrText(s.medianOverheardSnr), unit: s.medianOverheardSnr == null ? '' : 'dB', lines: const ['Overheard only']),
    s.bothWays.isNotEmpty
        ? (label: 'It heard you', value: snrText(s.itHeardYou), unit: 'dB', lines: ['Best ${snrText(s.bothWays.map((b) => b.$2).reduce(math.max))} dB', plural(s.bothWays.length, 'nearby check')])
        : (label: 'It heard you', value: none, unit: '', lines: r.readings.any((x) => x.kind == ReadingKind.check) ? const ['Not kept with its checks'] : const ['Not measured', 'No check answered']),
    (label: 'Heard in', value: intText(r.hexes.length), unit: r.hexes.length == 1 ? 'hexagon' : 'hexagons', lines: ['${intText(good)} good or better', 'on this drive']),
    r.position != null
        ? (label: 'Farthest', value: f.distTile(s.farthestM).value, unit: f.distTile(s.farthestM).unit, lines: ['Nearest ${f.dist(s.nearestM)}', 'Heard direct'])
        : (label: 'Farthest', value: none, unit: '', lines: ['Position unknown', if (r.known && !r.named) 'Shared ID']),
    (label: 'First heard', value: clock.first, unit: clock.length > 1 ? clock[1] : '', lines: [if (r.readings.isNotEmpty) 'Last ${f.time(r.readings.last.t)}', '${plural(all, 'time')} direct']),
  ];
}

/// One repeater's signal is the median of its replies everywhere: list, page, card and PDF. Overheard packets stand in only
/// when it never replied, and the card says so.
double? signalOf(ReportRepeater r) => r.stats.medianReplySnr ?? r.stats.medianOverheardSnr;

({String snr, String hexagons, String far}) repeaterCard(ReportRepeater r, ReportFmt f) =>
    (snr: '${snrText(signalOf(r))} dB${r.stats.medianReplySnr == null ? ' overheard' : ''}', hexagons: plural(r.hexes.length, 'hexagon'), far: r.position != null ? f.dist(r.stats.farthestM) : 'position unknown');

/// What the readout above "Along the drive" says about one ping.
List<String> readout(ReportModel m, ReportPoint x, ReportFmt f) {
  final s = m.sentById[x.p.id];
  if (s == null) return const [];
  return [
    f.time(x.t),
    s.answered ? '${plural(s.repeaters, 'repeater')} replied' : 'No reply',
    if (s.snr != null) '${snrText(s.snr)} dB',
    if (x.p.noiseFloorDbm != null) '${dbmText(x.p.noiseFloorDbm)} dBm noise',
    if (x.p.speedMps != null) f.speedText(x.p.speedMps),
    if (x.altM != null) f.heightText(x.altM),
  ];
}

/// The credit the weather's licence asks for beside its figures; null when [facts] have none.
String? weatherCredit(List<Fact> facts) => facts.any((x) => const {'Weather', 'Humidity', 'Wind'}.contains(x.$1)) ? openMeteoCredit : null;

/// Radio, phone and weather: only what was recorded.
List<Fact> driveFacts(ReportData d, ReportModel m, ReportFmt f) {
  final out = <Fact>[];
  void add(String label, String? v) {
    if (v != null && v.isNotEmpty) out.add((label, v));
  }

  const near = Duration(minutes: 1);
  final samples = [for (final s in d.samples) if (!s.ts.isBefore(m.start.subtract(near)) && !s.ts.isAfter(m.end.add(near))) s]..sort((a, b) => a.ts.compareTo(b.ts));
  final radio = [for (final s in samples) if (s.src == SampleSource.radio) s], phone = [for (final s in samples) if (s.src == SampleSource.phone) s];
  // The radio counts since it started. A smaller number at the end means it restarted, and then the difference says nothing.
  int? grown(int? Function(DriveSample s) get) {
    if (radio.length < 2) return null;
    final x = get(radio.first), y = get(radio.last);
    return x != null && y != null && y >= x ? y - x : null;
  }

  final secs = radio.length < 2 ? 0 : radio.last.ts.difference(radio.first.ts).inMilliseconds / 1000;
  String? air(int? v) => v == null || secs < 60 ? null : '${(100 * v / secs).toStringAsFixed(1)}%';
  String? count(int? v) => v == null ? null : intText(v);
  String? range(Iterable<int> v, String unit) {
    if (v.isEmpty) return null;
    final lo = v.reduce(math.min), hi = v.reduce(math.max);
    return (lo == hi ? '$lo$unit' : '$lo to $hi$unit').replaceAll('-', '−');
  }

  String? battery(List<DriveSample> of) {
    final v = [for (final s in of) ?s.battPct];
    return v.isEmpty ? null : (v.first == v.last ? '${v.first}%' : '${v.first}% to ${v.last}%');
  }

  add('Packets received', count(grown((s) => s.pkts?.recv)));
  add('Receive errors', count(grown((s) => s.pkts?.recvErrors)));
  add('Air time receiving', air(grown((s) => s.rxAirS)));
  add('Air time sending', air(grown((s) => s.txAirS)));
  add('Radio temperature', range([for (final s in radio) if (s.mcuTempC != null) f.temp(s.mcuTempC!)], ' ${f.tempUnit}'));
  add('Radio battery', battery(radio));
  add('Phone battery', battery(phone));
  final gps = medianOf([for (final x in m.points) ?x.p.gpsAccuracyM]);
  add('GPS accuracy', gps == null ? null : '${f.short(gps)} median');
  final hours = [for (final w in d.weather) if (!w.at.isBefore(m.start.subtract(const Duration(hours: 1))) && !w.at.isAfter(m.end)) w];
  add('Weather', range([for (final w in hours) if (w.temperatureC != null) f.temp(w.temperatureC!)], ' ${f.tempUnit}'));
  add('Humidity', range([for (final w in hours) if (w.humidityPct != null) w.humidityPct!.round()], '%'));
  add('Wind', range([for (final w in hours) if (w.windMs != null) f.speed(w.windMs!).round()], ' ${f.speedUnit}'));
  final r = d.radio, type = d.antenna.type;
  add('Radio', [d.companionModel ?? d.companionName, if (r.txDbm != null) '${trimmed(r.txDbm!)} dBm'].nonNulls.join(', '));
  add('Settings', [if (r.freqMhz != null) '${trimmed(r.freqMhz!, 4)} MHz', if (r.sf != null) 'SF${r.sf}', if (r.bwKhz != null) '${trimmed(r.bwKhz!, 3)} kHz'].join(', '));
  add('Antenna', [if (type != null && type.isNotEmpty) '${type[0].toUpperCase()}${type.substring(1)}', if (d.antenna.gainDbi != null) '${trimmed(d.antenna.gainDbi!, 2)} dBi'].join(', '));
  add('Firmware', d.companionFirmware?.replaceFirst(RegExp(r'-[0-9a-f]{7,}$'), ''));
  add('App', d.app);
  return out;
}
