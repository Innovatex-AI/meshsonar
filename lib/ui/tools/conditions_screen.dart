// Tools > Conditions (build 92): will radio reach further than usual tonight? The LoRa Lab's tropospheric outlook for where
// you are (the phone, else the region you view): now, the next hours, last night's long links and how well the outlook has
// matched what our observers heard. Reads the site's public conditions endpoint (lib/core/conditions_api.dart); needs the
// internet, not the radio.
//
// Keys: 'tool-conditions', 'conditions-now', 'conditions-hour-<i>', 'conditions-last-night', 'conditions-unavailable',
// 'conditions-retry'.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/conditions_api.dart';
import '../../core/region_dataset_fetch.dart' show RegionFetch;
import '../../core/startup_location.dart' show MapStartKind;
import '../../core/time_format.dart' as tf;
import '../app.dart';
import '../design/adaptive_tiles.dart';
import '../map/map_preview.dart';
import 'tool_kit.dart' show ToolMap;

/// Tests replace it.
ConditionsApi Function(String baseUrl) conditionsApiFactory = (b) => ConditionsApi(b);

/// The picture for a frame URL. Tests replace it (no network).
ImageProvider Function(Uri url) conditionsFrameImage = (u) => NetworkImage(u.toString());

class ConditionsScreen extends StatefulWidget {
  /// Where to ask about; null = the phone, else the viewed region's centre.
  final ({double lat, double lon})? at;
  final DateTime Function() now;

  /// The server; null = the app's server setting.
  final String? baseUrl;
  const ConditionsScreen({super.key, this.at, this.now = DateTime.now, this.baseUrl});

  @override
  State<ConditionsScreen> createState() => _ConditionsScreenState();
}

class _ConditionsScreenState extends State<ConditionsScreen> {
  RegionFetch<Conditions>? _res;
  ConditionsIndex? _index;
  ConditionsApi? _api;
  ({double lat, double lon})? _at;
  bool _loading = false;
  String _where = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_res == null && !_loading) _load();
  }

  ({double lat, double lon})? _spot() {
    if (widget.at != null) {
      _where = 'this spot';
      return widget.at;
    }
    final s = AppScope.read(context);
    final m = s.mapStart;
    if (m.lat == null || m.lon == null) return null;
    _where = m.kind == MapStartKind.phone ? 'where you are' : (s.viewingRegion?.name ?? 'your region');
    return (lat: m.lat!, lon: m.lon!);
  }

  Future<void> _load() async {
    final spot = _spot();
    if (spot == null) {
      setState(() => _res = const RegionFetch.fail('Turn on location, or pick a region, to see conditions near you.'));
      return;
    }
    setState(() => _loading = true);
    final api = _api = conditionsApiFactory(widget.baseUrl ?? AppScope.read(context).settings.serverUrl);
    _at = spot;
    final rs = await Future.wait([api.fetch(spot.lat, spot.lon), api.fetchIndex()]);
    if (!mounted) return;
    setState(() {
      _res = rs[0] as RegionFetch<Conditions>;
      // The map is extra: without the index the page still shows the numbers.
      _index = (rs[1] as RegionFetch<ConditionsIndex>).data;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _res;
    return Scaffold(
      key: const Key('tool-conditions'),
      appBar: AppBar(title: const Text('Propagation Lab')),
      body: SafeArea(
        child: r == null || (_loading && r.data == null)
            ? const Center(child: CircularProgressIndicator.adaptive())
            : r.data == null
                ? _unavailable(context, r)
                : RefreshIndicator.adaptive(onRefresh: _load, child: _body(context, r.data!)),
      ),
    );
  }

  Widget _unavailable(BuildContext context, RegionFetch<Conditions> r) {
    final msg = r.notFound ? 'Conditions aren\'t published for this area yet.' : r.error ?? 'Conditions aren\'t available right now.';
    return Center(
      key: const Key('conditions-unavailable'),
      child: Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(msg, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: Gap.l),
          FilledButton(key: const Key('conditions-retry'), onPressed: _load, child: const Text('Try again')),
        ]),
      ),
    );
  }

  Widget _body(BuildContext context, Conditions c) {
    final t = Theme.of(context);
    final now = widget.now().toUtc();
    final cur = c.hourAt(now);
    final ahead = c.ahead(now);
    final best = c.bestAhead(now);
    final band = c.band;
    return ListView(
      padding: const EdgeInsets.only(bottom: Gap.xl),
      children: [
        if (cur != null) _NowCard(hour: cur, band: band, where: _where, far: c.ductRuleFar),
        if (best != null && best.outlook > (cur?.outlook ?? 0))
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
            child: Text('Best ahead: ${hourOutlook(best).word.toLowerCase()} around ${tf.hourLabel(best.t.toLocal())}.', style: t.textTheme.bodyMedium),
          ),
        if (_index != null && _api != null && _index!.drawable.isNotEmpty) ...[
          _heading('Map'),
          ConditionsMap(index: _index!, api: _api!, at: _at, now: now),
        ],
        if (ahead.isNotEmpty) ...[
          _heading('Next hours'),
          for (var i = 0; i < ahead.length; i++) _HourRow(key: Key('conditions-hour-$i'), hour: ahead[i], band: band),
        ],
        if (c.lastNight.isNotEmpty) ...[
          _heading('Long links last night'),
          if (c.lastNightNote != null)
            Padding(padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs), child: Text(_sentence(c.lastNightNote!), style: t.textTheme.bodySmall)),
          for (final l in c.lastNight.take(10))
            AppListTile(
              key: l == c.lastNight.first ? const Key('conditions-last-night') : null,
              title: Text(AppScope.unitsOf(context).distance(l.km * 1000.0)),
              subtitle: Text([if (l.region != null) l.region!, if (l.hour != null) tf.hourLabel(l.hour!.toLocal())].join(', ')),
            ),
        ],
        if (cur != null) ...[
          _heading('How it is worked out'),
          ConditionsMath(hour: cur, band: band),
        ],
        _heading('About this outlook'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.l),
          child: Text(_about(c), style: t.textTheme.bodySmall),
        ),
      ],
    );
  }

  static Widget _heading(String text) => Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.xs),
          child: Semantics(header: true, child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
        ),
      );

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}${s.endsWith('.') ? '' : '.'}';

  String _about(Conditions c) {
    final parts = <String>[
      'k is the effective earth-radius factor: 1.33 is standard air, higher bends signals further over the horizon. A duct traps the signal in a layer and can carry it hundreds of km.',
      if (c.liftNight != null && c.scoredPairs != null)
        'Checked against ${c.scoredPairs} pairs of radios: on nights with a better outlook, long links were heard ${c.liftNight!.toStringAsFixed(2)} times as often.',
      if (c.generated != null) 'Updated ${tf.relativeTime(c.generated)}.',
      ?c.attribution,
    ];
    return parts.join(' ');
  }
}

class _NowCard extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  final String where;
  final double? far;
  const _NowCard({required this.hour, required this.band, required this.where, this.far});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final duct = hour.ductOn(band);
    final o = hourOutlook(hour);
    final color = _toneColor(context, o.tone);
    return Card(
      key: const Key('conditions-now'),
      margin: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0),
      child: Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Now, ${where.isEmpty ? 'near you' : where}', style: t.textTheme.labelLarge),
          const SizedBox(height: Gap.xs),
          Text(o.word, style: t.textTheme.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
          const SizedBox(height: Gap.s),
          _Meter(value: hour.outlook, color: color),
          const SizedBox(height: Gap.s),
          Wrap(spacing: Gap.l, runSpacing: Gap.xs, children: [
            Text('Outlook ${hour.outlook} of 10', style: t.textTheme.bodyMedium),
            if (hour.k != null) Text('k ${hour.k!.toStringAsFixed(2)}', style: t.textTheme.bodyMedium),
            if (hour.extraRangePct != null) Text('${_signed(hour.extraRangePct!)}% range', style: t.textTheme.bodyMedium),
            Text(duct ? 'Duct at $band MHz' : 'No duct at $band MHz', style: t.textTheme.bodyMedium?.copyWith(fontWeight: duct ? FontWeight.w600 : null)),
          ]),
          const SizedBox(height: Gap.s),
          // The site's sentence (nowSentence): it explains "duct possible" next to a short or shrinking range.
          Text(nowSentence(hour, far: far),
              key: Key(!hour.ductOn('915') && hour.ductPossible ? 'conditions-duct-possible' : 'conditions-now-text'),
              style: t.textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _HourRow extends StatelessWidget {
  final ConditionsHour hour;
  final String band;
  const _HourRow({super.key, required this.hour, required this.band});

  @override
  Widget build(BuildContext context) {
    final duct = hour.ductOn(band);
    final parts = [
      if (hour.k != null) 'k ${hour.k!.toStringAsFixed(2)}',
      if (hour.extraRangePct != null) '${_signed(hour.extraRangePct!)}% range',
      if (duct) 'duct' else if (hour.ductPossible && !hour.ductOn('915')) 'duct possible',
    ];
    final o = hourOutlook(hour);
    // At the largest text an hour is one or two lines: the time and the word, plus "Duct" when there is one.
    if (largeAccessibilityText(context)) {
      return AppListTile(
        title: Text('${tf.hourLabel(hour.t.toLocal())}: ${o.word}${duct ? '. Duct' : ''}'),
      );
    }
    return AppListTile(
      title: Text('${tf.hourLabel(hour.t.toLocal())}  ${o.word}'),
      subtitle: Text(parts.join(', ')),
      trailing: SizedBox(width: 56, child: _Meter(value: hour.outlook, color: _toneColor(context, o.tone))),
    );
  }
}

class _Meter extends StatelessWidget {
  final int value;
  final Color color;
  const _Meter({required this.value, required this.color});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: value / 10, minHeight: 6, color: color, backgroundColor: color.withValues(alpha: 0.18)),
        ),
      );
}

String _signed(int v) => v > 0 ? '+$v' : '$v';

/// Grey for normal air, then the coverage greens for better reach, the accent for a duct.
/// An outlook tone's colour (the site's calm / some / good / duct).
Color _toneColor(BuildContext context, OutlookTone tone) {
  final m = MeshSonarColors.of(context);
  return switch (tone) {
    OutlookTone.calm => Theme.of(context).colorScheme.outline,
    OutlookTone.some => m.levelGood,
    OutlookTone.good => m.levelStrong,
    OutlookTone.duct => Theme.of(context).colorScheme.primary,
  };
}

/// The outlook map: the lab's 915 MHz picture for one hour over the whole US and Canada frame, last night's long links as
/// lines, your spot as a dot, and a slider through the hours that have a picture (analysis then forecast).
class ConditionsMap extends StatefulWidget {
  final ConditionsIndex index;
  final ConditionsApi api;
  final ({double lat, double lon})? at;
  final DateTime now;
  const ConditionsMap({super.key, required this.index, required this.api, required this.now, this.at});

  @override
  State<ConditionsMap> createState() => _ConditionsMapState();
}

class _ConditionsMapState extends State<ConditionsMap> {
  late int _i = widget.index.indexAt(widget.now) ?? 0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final frames = widget.index.drawable;
    final f = frames[_i.clamp(0, frames.length - 1)];
    final ix = widget.index;
    final bounds = LatLngBounds(LatLng(ix.south, ix.west), LatLng(ix.north, ix.east));
    final at = widget.at;
    final center = at == null ? bounds.center : LatLng(at.lat, at.lon);
    // The website's colours (lab bin/build_app.py), so the app and meshsonar.com/propagation read the same.
    const linkColor = Color(0xFFC2410C);
    final label = '${f.forecast ? 'Forecast' : 'Analysis'}, ${tf.dateTime(f.t.toLocal())}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l),
        child: Semantics(
          label: 'Conditions map, $label',
          excludeSemantics: true,
          child: ClipRRect(
            key: const Key('conditions-map'),
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 260,
              child: MapPreview(
                center: center,
                zoom: at == null ? 3 : 5,
                minZoom: 3,
                maxZoom: 9,
                interaction: MapPreviewInteraction.pan,
                tiles: ToolMap.tilesEnabled,
                overlays: [
                  OverlayImageLayer(overlayImages: [
                    OverlayImage(
                      key: ValueKey('conditions-frame-${f.stamp}'),
                      bounds: bounds,
                      opacity: 0.8,
                      imageProvider: conditionsFrameImage(widget.api.frameUri(f)),
                    ),
                  ]),
                  if (ix.lastNight.isNotEmpty)
                    PolylineLayer(polylines: [
                      for (final l in ix.lastNight)
                        Polyline(points: [LatLng(l.aLat, l.aLon), LatLng(l.bLat, l.bLon)], strokeWidth: 2.5, color: linkColor),
                    ]),
                  if (at != null)
                    MarkerLayer(markers: [
                      Marker(
                        point: LatLng(at.lat, at.lon),
                        width: 18,
                        height: 18,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: linkColor, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                        ),
                      ),
                    ]),
                ],
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, 0),
        child: Text(label, key: const Key('conditions-map-time'), style: t.textTheme.bodyMedium),
      ),
      if (frames.length > 1)
        Slider.adaptive(
          key: const Key('conditions-map-slider'),
          value: _i.toDouble().clamp(0, frames.length - 1.0),
          min: 0,
          max: frames.length - 1.0,
          divisions: frames.length - 1,
          semanticFormatterCallback: (_) => label,
          onChanged: (v) => setState(() => _i = v.round()),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l),
        child: Wrap(key: const Key('conditions-map-key'), spacing: Gap.m, runSpacing: Gap.xs, children: const [
          _Swatch(Color(0xFF2878A5), '10-25% further'),
          _Swatch(Color(0xFFE6D250), '45%'),
          _Swatch(Color(0xFFDC323C), '80%+'),
          _Swatch(Color(0xFFFF4628), 'Duct'),
          _Swatch(linkColor, 'Long link last night', line: true),
        ]),
      ),
    ]);
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  final String label;
  final bool line;
  const _Swatch(this.color, this.label, {this.line = false});

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: line ? 3 : 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: Gap.xs),
        Flexible(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      ]);
}

/// "Show the math" (Andy, Dec 6): the numbers behind the outlook for the hour on screen, with a picture of what k does to
/// the radio horizon. Formulas are the lab's (bin/build_app.py): extra range = (sqrt(k / (4/3)) - 1) x 100, a duct when the
/// refractivity gradient below 1 km reaches -157 N/km, outlook = extra range / 12 (at least 8 with a duct at the band).
class ConditionsMath extends StatelessWidget {
  final ConditionsHour hour;
  final String band;

  /// Antenna height for the horizon example (a typical repeater).
  final double antennaM;
  const ConditionsMath({super.key, required this.hour, required this.band, this.antennaM = 10});

  static const double earthKm = 6371;
  static const double standardK = 4 / 3;

  /// Radio horizon of an antenna [hM] metres up for effective earth-radius factor [k], km: sqrt(2 k R h).
  static double horizonKm(double k, double hM) => math.sqrt(2 * k * earthKm * hM / 1000);

  /// Extra range over standard air, percent.
  static double extraPct(double k) => (math.sqrt(k / standardK) - 1) * 100;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final units = AppScope.unitsOf(context);
    final k = hour.k ?? standardK;
    final h0 = horizonKm(standardK, antennaM), h1 = horizonKm(k, antennaM);
    final extra = extraPct(k);
    final duct = hour.ductOn(band);
    final g = hour.gminNPerKm;
    final fromRange = (extra.clamp(0, 120) / 12).round();
    final mono = t.textTheme.bodyMedium?.copyWith(fontFeatures: const [ui.FontFeature.tabularFigures()]);
    Widget step(String title, String body, {Key? key}) => Padding(
          key: key,
          padding: const EdgeInsets.only(top: Gap.s),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.textTheme.titleSmall),
            Text(body, style: mono),
          ]),
        );
    return Padding(
      key: const Key('conditions-math'),
      padding: const EdgeInsets.symmetric(horizontal: Gap.l),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          label: 'Picture: a ${units.height(antennaM)} antenna reaches ${units.distance(h0 * 1000)} in standard air and ${units.distance(h1 * 1000)} now.',
          excludeSemantics: true,
          child: SizedBox(height: 120, child: CustomPaint(painter: _HorizonPainter(k: k, colors: t.colorScheme, ducting: duct))),
        ),
        Wrap(spacing: Gap.m, runSpacing: Gap.xs, children: [
          _Swatch(t.colorScheme.outline, 'Standard air, k 1.33', line: true),
          _Swatch(t.colorScheme.primary, 'Now, k ${k.toStringAsFixed(2)}', line: true),
        ]),
        step('1. Bending (k)',
            'The weather model gives k = ${k.toStringAsFixed(2)} for this hour. 1.33 is standard air; more bends the signal further round the earth.'),
        step('2. Horizon',
            'Horizon = √(2 × k × earth radius × height). For a ${units.height(antennaM)} antenna: ${units.distance(h0 * 1000)} in standard air, ${units.distance(h1 * 1000)} now.'),
        step('3. Extra range', '(√(k ÷ 1.33) − 1) × 100 = ${extra >= 0 ? '+' : ''}${extra.toStringAsFixed(0)}%'),
        step(
            '4. Duct',
            g == null
                ? 'A duct forms when refractivity falls by 157 N-units per km or faster in the lowest kilometre.'
                : 'Sharpest drop in the lowest km: $g N/km. A duct needs −157 or steeper: ${duct ? 'there is one at $band MHz' : 'no duct at $band MHz'}.'),
        step('5. Outlook', 'Extra range ÷ 12 = $fromRange${duct ? ', raised to at least 8 for the duct' : ''}. Outlook ${hour.outlook} of 10.',
            key: const Key('conditions-math-outlook')),
      ]),
    );
  }
}

/// The earth's curve with an antenna on the left, a standard-air ray and this hour's ray, each ending at its horizon.
class _HorizonPainter extends CustomPainter {
  final double k;
  final ColorScheme colors;
  final bool ducting;
  _HorizonPainter({required this.k, required this.colors, required this.ducting});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    // Ground: a gentle arc (exaggerated curvature).
    double groundY(double x) => h * 0.55 + (x / w) * (x / w) * h * 0.4;
    final ground = ui.Path()..moveTo(0, groundY(0));
    for (var x = 0.0; x <= w; x += 4) {
      ground.lineTo(x, groundY(x));
    }
    canvas.drawPath(ground, Paint()
      ..color = colors.outlineVariant
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    // Antenna.
    final ax = w * 0.06, top = groundY(ax) - h * 0.28;
    canvas.drawLine(Offset(ax, groundY(ax)), Offset(ax, top), Paint()
      ..color = colors.onSurface
      ..strokeWidth = 2);
    void ray(double kk, Color c, double width) {
      // Horizon scales with sqrt(k); standard air ends at 45% of the width. A duct is drawn reaching the far edge.
      final reach = (ducting && kk == k) ? w * 0.98 : (w * 0.45 * math.sqrt(kk / (4 / 3))).clamp(w * 0.12, w * 0.98);
      final end = Offset(reach, groundY(reach) - 2);
      // More bending (higher k) bows the ray down toward the ground.
      final bow = (kk / (4 / 3) - 1).clamp(-0.5, 2.0) * h * 0.12;
      final mid = Offset((ax + reach) / 2, (top + end.dy) / 2 + bow);
      final p = ui.Path()
        ..moveTo(ax, top)
        ..quadraticBezierTo(mid.dx, mid.dy, end.dx, end.dy);
      canvas.drawPath(p, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = width);
      canvas.drawCircle(end, 3.5, Paint()..color = c);
    }

    ray(4 / 3, colors.outline, 2);
    ray(k, colors.primary, 3);
  }

  @override
  bool shouldRepaint(_HorizonPainter old) => old.k != k || old.ducting != ducting || old.colors != colors;
}
