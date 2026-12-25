// Build 88 native Analytics pages (RF / Signal, RF Health, Node counts, Roles, Clock Health): parsing of the live shapes
// (cmh, 2026-12-06), what each page shows, the shared loading / offline / not-live states, and small phones at large text.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/v1/insights_pages_api.dart';
import 'package:meshsonar/core/v1/packet_models.dart' show packetTypeLabel;
import 'package:meshsonar/core/v1/v1_client.dart' show V1Client, resetV1NotLive;
import 'package:meshsonar/ui/network/analytics/analytics_section.dart';
import 'package:meshsonar/ui/network/analytics/insights_pages.dart';
import 'package:meshsonar/ui/theme.dart';

const base = 'https://cmh.meshsonar.com';
const k1 = '4f199584624bb836b6236a1becf56c22dc204f37e5775eda542895a88c4c164c';
const k2 = 'c48e58a12ba6d3040af2806c373e80452ef09c6a06b4d67eb82fa9cd3b69af65';

Map<String, dynamic> meta({String state = 'ready', String? reason}) => {
      'apiVersion': '1.0',
      'region': {'slug': 'cmh', 'name': 'Columbus, US', 'kind': 'region'},
      'generatedAt': '2026-12-06T00:50:00.000Z',
      'dataAt': '2026-12-06T00:49:00.000Z',
      'status': {'state': state, 'reason': reason},
    };

Map<String, dynamic> obs(String name) => {'id': name.toLowerCase(), 'name': name, 'kind': 'fixed', 'src': 'meshsonar'};
Map<String, dynamic> node(String key, String name, String role) => {'key': key, 'name': name, 'role': role};
List<List<Object>> hours(List<num> v) => [for (var i = 0; i < v.length; i++) ['2026-12-05T${(i + 10).toString().padLeft(2, '0')}:00:00.000Z', v[i]]];

final signal = {
  'snr': {'min': -11, 'max': 14, 'mean': 4.03, 'median': 4.5, 'std': 5.9, 'histogram': {'from': -30, 'binWidth': 1, 'counts': [for (var i = 0; i < 51; i++) i >= 19 && i <= 44 ? (i % 7) + 1 : 0]}},
  'rssi': {'min': -125, 'max': -5, 'mean': -79.2, 'median': -92.5, 'std': 31, 'histogram': {'from': -140, 'binWidth': 5, 'counts': [for (var i = 0; i < 27; i++) i >= 3 && i <= 26 ? 2 : 0]}},
  'sizeHistogram': {'from': 0, 'binWidth': 10, 'counts': [1, 2]},
  'packetsPerHour': hours([120, 160, 90, 140]),
  'byType': [
    {'type': 'GRP_TXT', 'packets': 900, 'snrMean': 3.2},
    {'type': 'ADVERT', 'packets': 2000, 'snrMean': 5.1},
  ],
  'noiseFloor': [
    {'observer': obs('Brook Echo'), 'series': hours([-112, -110, -111])},
  ],
  'scatter': {'columns': ['snr', 'rssi'], 'rows': [[1, -90]], 'sampled': true, 'max': 500},
  'excluded': {'outsideObserversInNoise': true},
};

final nodes = {
  'statusCounts': {'active': 121, 'degraded': 56, 'silent': 103, 'unknown': 0},
  'roleCounts': {'repeater': 159, 'room': 15, 'sensor': 1, 'companion': 104, 'unknown': 1},
  'total': 280,
  'top': {
    'mostActive': [
      {'node': node(k1, 'Hilltop RPT', 'repeater'), 'value': 5120, 'lastHeardAt': '2026-12-06T00:40:00.000Z'},
      {'node': node(k2, 'Downtown', 'repeater'), 'value': 2400, 'lastHeardAt': '2026-12-06T00:41:00.000Z'},
    ],
    'bestSignal': [
      {'node': node(k2, 'Downtown', 'repeater'), 'value': 11.5, 'lastHeardAt': '2026-12-06T00:41:00.000Z'},
    ],
    'mostObserved': <Object>[],
    'recent': <Object>[],
  },
};

final rfHealth = {
  'observers': [
    {'observer': obs('Quiet One'), 'nowDbm': -118, 'meanDbm': -116, 'maxDbm': -110, 'samples': 288, 'lastAt': '2026-12-06T00:45:00.000Z', 'spark': [-118, -117, -118], 'batteryMv': null, 'airtimeTxPct1h': 0.8, 'airtimeRxPct1h': 4.2, 'dutyCycleWarn': false},
    {'observer': obs('Noisy Roof'), 'nowDbm': -84, 'meanDbm': -95, 'maxDbm': -80, 'samples': 288, 'lastAt': '2026-12-06T00:45:00.000Z', 'spark': [-96, -90, -84], 'batteryMv': 4012, 'airtimeTxPct1h': 12.5, 'airtimeRxPct1h': 20, 'dutyCycleWarn': true},
  ],
  'sparkPoints': 24,
  'thresholds': {'warningDbm': -100, 'criticalDbm': -85, 'dutyCycleWarnPct': 10},
};

final clocks = {
  'nodes': [
    {'node': node(k1, 'Hilltop RPT', 'repeater'), 'severity': 'absurd', 'skewS': -1.6e9, 'skewRecentS': -1.6e9, 'driftSPerDay': null, 'bimodal': false, 'samples': 40, 'lastAt': '2026-12-06T00:40:00.000Z'},
    {'node': node(k2, 'Downtown', 'repeater'), 'severity': 'warning', 'skewS': 420, 'skewRecentS': 410, 'driftSPerDay': 2, 'bimodal': false, 'samples': 12, 'lastAt': '2026-12-06T00:41:00.000Z'},
  ],
  'observers': <Object>[],
  'counts': {'ok': 200, 'warning': 10, 'critical': 3, 'absurd': 7, 'no_clock': 60},
  'withoutClock': 60,
};

http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

/// A server that answers every insights read; [fail] turns one path into an error.
MockClient server(List<Uri> seen, {String? notLive, bool offline = false, String? partial}) => MockClient((r) async {
      seen.add(r.url);
      if (offline) throw const SocketExceptionLike();
      final p = r.url.path.replaceFirst('/v1/', '');
      if (p == notLive) return http.Response('<html>not here</html>', 404, headers: {'content-type': 'text/html'});
      final data = switch (p) {
        'insights/signal' => signal,
        'insights/nodes' => nodes,
        'insights/rf-health' => rfHealth,
        'insights/clocks' => clocks,
        _ => null,
      };
      if (data == null) return json({'error': 'no'}, 404);
      return json({'data': data, 'meta': meta(state: partial == null ? 'ready' : 'partial', reason: partial)});
    });

class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}

Widget wrap(Widget child, {Brightness b = Brightness.light, double text = 1}) => MaterialApp(
      theme: meshSonarTheme(b),
      home: Builder(builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: Scaffold(body: child))),
    );

void main() {
  final seen = <Uri>[];
  setUp(() {
    resetV1NotLive();
    seen.clear();
    insightsPagesApiFactory = (b) => InsightsPagesApi(b, client: V1Client(b, client: server(seen)));
  });

  group('parsing', () {
    test('signal: stats, trimmed histogram, types most first, noise per observer', () {
      final s = SignalInsights.parse(signal);
      expect(s.snr!.median, 4.5);
      expect(s.snrHistogram!.usedRange, (first: 19, last: 44));
      expect(s.byType.map((e) => e.type), ['ADVERT', 'GRP_TXT']);
      expect(s.perHour.length, 4);
      expect(s.noise.single.observer, 'Brook Echo');
      expect(s.noise.single.series, [-112, -110, -111]);
    });

    test('missing or wrong fields give nulls and empty lists, never a made-up zero', () {
      final two = SignalInsights.parse({
        'byType': [
          {'type': 'ADVERT', 'packets': 9, 'snrMean': 5},
          {'type': 'UNKNOWN', 'packets': 3, 'snrMean': 4},
          {'type': 'UNKNOWN', 'packets': 1, 'snrMean': 8},
        ]
      });
      expect([for (final r in two.byType) (r.type, r.packets, r.snrMean)], [('ADVERT', 9, 5.0), ('UNKNOWN', 4, 5.0)]);
      final s = SignalInsights.parse({'snr': 'x', 'byType': [{'type': 'ADVERT'}], 'noiseFloor': [{}]});
      expect(s.snr, isNull);
      expect(s.byType, isEmpty);
      expect(s.noise, isEmpty);
      expect(s.isEmpty, isTrue);
      expect(NodeCountInsights.parse(null).total, isNull);
      expect(RfHealthInsights.parse({'observers': [{'observer': obs('A')}]}).observers.single.nowDbm, isNull);
      expect(ClockInsights.parse({'nodes': [{'node': {}}]}).nodes, isEmpty);
    });

    test('rf health: noisiest first and levels from the server thresholds', () {
      final h = RfHealthInsights.parse(rfHealth);
      expect(h.observers.first.observer, 'Noisy Roof');
      expect(h.levelOf(-84), 'high');
      expect(h.levelOf(-95), 'raised');
      expect(h.levelOf(-118), 'ok');
    });

    test('clock words', () {
      expect(clockSkewText(42), '42 s fast');
      expect(clockSkewText(-420), '7 min slow');
      expect(clockSkewText(7200), '2 h fast');
      expect(clockSkewText(-86400 * 40), '40 days slow');
      expect(clockSkewText(-1.6e9), '51 years slow');
      expect(clockSeverityLabel('absurd'), 'Clock not set');
      expect(packetTypeLabel('TXT_MSG'), 'Direct message');
      expect(packetTypeLabel('NEWKIND'), 'Other');
    });
  });

  group('pages', () {
    testWidgets('RF / Signal: figures, histograms, kinds of packets, noise; the window picker reloads', (t) async {
      t.view.physicalSize = const Size(375, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(wrap(const SignalPanel(baseUrl: base)));
      expect(find.byKey(const Key('insights-signal-loading')), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.text('4.5 dB'), findsOneWidget);
      expect(find.text('-93 dBm'), findsOneWidget);
      expect(find.text('510'), findsOneWidget, reason: 'packets in the window: 120 + 160 + 90 + 140');
      expect(find.byKey(const Key('insights-signal-snr-histogram')), findsOneWidget);
      expect(find.byKey(const Key('insights-signal-rssi-histogram')), findsOneWidget);
      expect(find.text('Announce'), findsOneWidget);
      expect(find.text('Channel message'), findsOneWidget);
      expect(find.text('Brook Echo'), findsOneWidget);
      expect(seen.last.queryParameters['window'], '24h');
      await t.tap(find.text('7 days'));
      await t.pumpAndSettle();
      expect(seen.last.queryParameters['window'], '7d');
    });

    testWidgets('a value ends at the right edge of its bar, and the last histogram number under the last column', (t) async {
      t.view.physicalSize = const Size(375, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(wrap(const SignalPanel(baseUrl: base)));
      await t.pumpAndSettle();
      for (final id in ['snr', 'rssi']) {
        final h = find.byKey(Key('insights-signal-$id-histogram'));
        final last = find.descendant(of: h, matching: find.byType(Text)).last;
        final box = t.renderObject<RenderParagraph>(find.descendant(of: last, matching: find.byType(RichText)));
        expect(box.localToGlobal(box.size.topRight(Offset.zero)).dx, moreOrLessEquals(t.getTopRight(h).dx, epsilon: 1));
        expect(box.textAlign, TextAlign.end);
      }
    });

    testWidgets('Node counts: totals by status and role, ranked lists without empty ones', (t) async {
      t.view.physicalSize = const Size(375, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(wrap(const NodeCountsPanel(baseUrl: base, regionSlug: 'cmh')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('insight-figure-total')), findsOneWidget);
      expect(find.text('280'), findsOneWidget);
      expect(find.text('121'), findsOneWidget);
      expect(find.text('Repeater'), findsOneWidget);
      expect(find.text('Most active'), findsOneWidget);
      expect(find.text('5,120 packets'), findsOneWidget);
      expect(find.text('Best heard'), findsOneWidget);
      expect(find.text('11.5 dB'), findsOneWidget);
      expect(find.text('Heard by the most observers'), findsNothing);
    });

    testWidgets('RF Health: noisiest first, airtime warning in words', (t) async {
      t.view.physicalSize = const Size(375, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(wrap(const RfHealthPanel(baseUrl: base)));
      await t.pumpAndSettle();
      final noisy = t.getTopLeft(find.byKey(const Key('insights-rf-health-Noisy Roof')));
      final quiet = t.getTopLeft(find.byKey(const Key('insights-rf-health-Quiet One')));
      expect(noisy.dy, lessThan(quiet.dy));
      expect(find.text('Sending more than 10% of the time in the last hour.'), findsOneWidget);
      expect(find.text('1'), findsOneWidget, reason: 'one observer noisy now');
    });

    testWidgets('Clock Health: counts and the worst nodes with plain offsets', (t) async {
      t.view.physicalSize = const Size(375, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(wrap(const ClockHealthPanel(baseUrl: base, regionSlug: 'cmh')));
      await t.pumpAndSettle();
      expect(find.text('20'), findsOneWidget, reason: '10 + 3 + 7 wrong');
      expect(find.text('51 years slow'), findsOneWidget);
      expect(find.text('7 min fast'), findsOneWidget);
      expect(seen.last.queryParameters['limit'], '50');
    });

    test('a clock is as wrong as its latest announces say, not as it was over the whole time', () {
      final d = ClockInsights.parse({
        'counts': {},
        'nodes': [
          {'node': node(k1, 'Orient', 'repeater'), 'severity': 'absurd', 'skewS': -1, 'skewRecentS': -12833000},
          {'node': node(k2, 'Old', 'repeater'), 'severity': 'warning', 'skewS': 420, 'skewRecentS': null},
        ],
      });
      expect([for (final r in d.nodes) r.skewS], [-12833000, 420]);
    });

    testWidgets('partial data says why; a server without the read says so with Try again', (t) async {
      insightsPagesApiFactory = (b) => InsightsPagesApi(b, client: V1Client(b, client: server(seen, partial: 'Some figures arrive later.')));
      await t.pumpWidget(wrap(const RfHealthPanel(baseUrl: base)));
      await t.pumpAndSettle();
      expect(find.text('Some figures arrive later.'), findsOneWidget);

      resetV1NotLive();
      insightsPagesApiFactory = (b) => InsightsPagesApi(b, client: V1Client(b, client: server(seen, notLive: 'insights/clocks')));
      await t.pumpWidget(wrap(const ClockHealthPanel(baseUrl: base, regionSlug: 'cmh')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('insights-clocks-error')), findsOneWidget);
      expect(find.byKey(const Key('insights-clocks-retry')), findsOneWidget);
    });

    testWidgets('small phone at 2x text, light and dark: every page fits with no overflow', (t) async {
      t.view.physicalSize = const Size(320, 568);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final pages = <(String, Widget)>[
        ('insights-signal', const SignalPanel(baseUrl: base)),
        ('insights-nodes', const NodeCountsPanel(baseUrl: base, regionSlug: 'cmh')),
        ('insights-rf-health', const RfHealthPanel(baseUrl: base)),
        ('insights-clocks', const ClockHealthPanel(baseUrl: base, regionSlug: 'cmh')),
      ];
      for (final b in Brightness.values) {
        for (final (id, page) in pages) {
          await t.pumpWidget(wrap(KeyedSubtree(key: ValueKey('$id-$b'), child: page), b: b, text: 2));
          await t.pumpAndSettle();
          final list = find.byKey(Key(id));
          expect(list, findsOneWidget);
          // Scroll the whole page through: any overflow throws during layout.
          for (var i = 0; i < 30; i++) {
            await t.drag(list, const Offset(0, -400));
            await t.pump();
          }
          expect(t.takeException(), isNull, reason: '$id $b');
        }
      }
    });
  });

  testWidgets('Analytics lists the native pages in place of the website rows', (t) async {
    t.view.physicalSize = const Size(375, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(wrap(AnalyticsSection(baseUrl: base, regionSlug: 'cmh', nativeRows: insightsNativeRows(baseUrl: base, regionSlug: 'cmh'))));
    await t.pumpAndSettle();
    for (final slug in ['rf-signal', 'rf-health', 'nodes', 'clock-health']) {
      expect(find.byKey(Key('analytics-tab-$slug')), findsOneWidget, reason: slug);
    }
    // The website's names, word for word.
    expect(find.text('Noise and airtime'), findsOneWidget);
    for (final r in insightsNativeRows(baseUrl: base, regionSlug: 'cmh')) {
      final site = analyticsTabOf(r.slug)!;
      expect((r.label, r.about), (site.label, site.about), reason: r.slug);
    }
    await t.tap(find.byKey(const Key('analytics-tab-nodes')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('analytics-native-nodes')), findsOneWidget);
    expect(find.byKey(const Key('insights-nodes')), findsOneWidget);
  });

  testWidgets('an old link to Roles opens Node counts', (t) async {
    await t.pumpWidget(wrap(AnalyticsSection(baseUrl: base, regionSlug: 'cmh', initialTab: 'roles', nativeRows: insightsNativeRows(baseUrl: base, regionSlug: 'cmh'))));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('analytics-native-nodes')), findsOneWidget);
    expect(analyticsTabOf('roles')?.slug, 'nodes', reason: 'All regions too');
  });
}
