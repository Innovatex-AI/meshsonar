// "Did my message get out?" (Dec 12 2026): GET /v1/messages/by-sender, the verdict, figures and one row per message.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/v1/channels_api.dart';
import 'package:meshsonar/core/v1/v1_client.dart' show resetV1NotLive;
import 'package:meshsonar/ui/network/analytics/my_messages_panel.dart';
import 'package:meshsonar/ui/theme.dart';

const base = 'https://cmh.meshsonar.com';

http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> msg(String id, {required int heardBy, required int hops, required String reach}) => {
      'id': id,
      'packetHash': id.padRight(16, '0'),
      'channel': {'id': 'public', 'name': 'Public'},
      'sender': 'Andy Base',
      'senderVerified': false,
      'text': 'test $id',
      'hidden': false,
      'senderTime': null,
      'firstSeen': '2026-12-11T20:00:00.000Z',
      'heardBy': heardBy,
      'hops': hops,
      'reach': reach,
    };

Map<String, dynamic> answer() => {
      'data': {
        'sender': 'Andy Base',
        'messages': [msg('aa01', heardBy: 1, hops: 0, reach: 'not_repeated'), msg('aa02', heardBy: 6, hops: 3, reach: 'ok')],
        'summary': {
          'verdict': 'patchy',
          'headline': 'Patchy: 1 of 2 messages did not travel far',
          'advice': ['1 message was not passed on by any repeater.', 'A message that no listener heard is not stored at all.'],
          'messages': 2,
          'heardByMedian': 3.5,
          'hopsMedian': 1.5,
          'notRepeated': 1,
          'fewListeners': 0,
          'typical': {'n': 42, 'heardByMedian': 5, 'heardByP25': 3, 'hopsMedian': 2, 'hopsP25': 1},
        },
      },
      'meta': {'apiVersion': '1.0', 'generatedAt': '2026-12-12T00:00:00.000Z', 'status': {'state': 'ready', 'reason': null}},
    };

void main() {
  final seen = <Uri>[];
  setUp(() {
    seen.clear();
    resetV1NotLive();
    channelsApiFactory = (b) => ChannelsApi(b, client: MockClient((r) async {
          seen.add(r.url);
          return json(answer());
        }));
  });
  tearDown(() => channelsApiFactory = (b) => ChannelsApi(b));

  Widget wrap(Widget child) => MaterialApp(theme: meshSonarTheme(Brightness.dark), home: Scaffold(body: child));

  test('parses the answer, flags and typical figures', () {
    final r = SenderReach.parse(answer()['data']);
    expect(r.verdict, 'patchy');
    expect(r.messages.map((m) => m.$2), [ReachFlag.notRepeated, ReachFlag.ok]);
    expect(r.typicalN, 42);
    expect(r.typicalHeardBy, 5);
    expect(r.notRepeated, 1);
  });

  testWidgets('with a name it checks straight away and shows verdict, figures and flagged rows', (t) async {
    await t.pumpWidget(wrap(const MyMessagesPanel(baseUrl: base, regionSlug: 'cmh', initialName: 'Andy Base')));
    await t.pumpAndSettle();
    final asked = seen.single;
    expect(asked.path, '/v1/messages/by-sender');
    expect(asked.queryParameters['sender'], 'Andy Base');
    expect(asked.queryParameters['window'], '7d');
    expect(find.byKey(const Key('my-messages-verdict-patchy')), findsOneWidget);
    expect(find.text('Patchy: 1 of 2 messages did not travel far'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('my-messages-figure-not-repeated'))).data, '1');
    expect(t.widget<Text>(find.byKey(const Key('my-messages-figure-heard'))).data, '3.5');
    expect(find.text('Listeners each (typical 5)'), findsOneWidget);
    expect(find.byKey(const Key('my-messages-flag-aa01')), findsOneWidget);
    expect(find.byKey(const Key('my-messages-flag-aa02')), findsNothing, reason: 'a message that got out carries no flag');
    expect(t.takeException(), isNull);
  });

  testWidgets('no name: explains, sends nothing until Check', (t) async {
    await t.pumpWidget(wrap(const MyMessagesPanel(baseUrl: base, regionSlug: 'cmh', initialName: '')));
    await t.pumpAndSettle();
    expect(seen, isEmpty);
    expect(find.text('How it works'), findsOneWidget);
    await t.enterText(find.byKey(const Key('my-messages-name')), 'Andy Base');
    await t.tap(find.byKey(const Key('my-messages-check')));
    await t.pumpAndSettle();
    expect(seen, hasLength(1));
    expect(find.byKey(const Key('my-messages-headline')), findsOneWidget);
  });
}
