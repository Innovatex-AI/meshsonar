// Stats push settings: the repeater's answer is read, and only what changed is sent.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/repeater_commands.dart';
import 'package:meshsonar/radio/repeater_push.dart';

void main() {
  final now = PushSettings.parse('on 360m slow 24h alerts on path zero: basic,link')!;

  test('reads the answer of the firmware, and nothing else', () {
    expect((now.on, now.alerts, now.intervalMinutes, now.slowHours, now.route), (true, true, 360, 24, PushRoute.zero));
    expect(now.fields, {'basic', 'link'});
    expect(PushSettings.parse('> off 15m slow 6h alerts off path flood: ')!.fields, isEmpty);
    for (final t in ['Unknown command', '??: push', 'Err - push is off', '']) {
      expect(PushSettings.parse(t), isNull, reason: t);
    }
  });

  test('only what changed is sent, the switch last', () {
    expect(now.changesTo(now), isEmpty);
    expect(now.changesTo(now.copyWith(on: false, intervalMinutes: 720, slowHours: 6, alerts: false, route: PushRoute.flood, fields: {'link', 'basic', 'wifi'})),
        ['set push.fields basic,link,wifi', 'set push.interval 12', 'set push.neighbors 6', 'set push.alerts off', 'set push.path flood', 'push off']);
    expect(now.changesTo(now.copyWith(intervalMinutes: 15)), ['set push.interval 15m']);
    expect(now.changesTo(now.copyWith(fields: {})), ['push off'], reason: 'nothing to send is off; the firmware refuses an empty list');
    expect(now.changesTo(now.copyWith(route: PushRoute.path), hops: 'A1B2, c3d4'), ['set push.path a1b2,c3d4']);
  });

  test('a path needs up to three IDs of one length', () {
    final path = now.copyWith(route: PushRoute.path);
    for (final ok in ['a1', 'a1b2,c3d4', 'A1B2C3, 010203, ffffff']) {
      expect(path.problem(now, ok), isNull, reason: ok);
    }
    for (final bad in ['', 'a1,b2c3', 'a1b', 'xy', 'a1,b2,c3,d4', 'a1,']) {
      expect(path.problem(now, bad), isNotNull, reason: bad);
    }
    expect(path.problem(path, ''), isNull, reason: 'empty keeps the saved path');
  });

  test('every command it can send is one the command line knows', () {
    for (final l in ['get push', 'push now', ...now.changesTo(now.copyWith(on: false, intervalMinutes: 720, slowHours: 6, alerts: false, route: PushRoute.flood, fields: {'basic'}))]) {
      expect(commandFor(l)?.group, CommandGroup.push, reason: l);
      expect(commandProblem(l), isNull, reason: l);
    }
    expect(isReadCommand('get push'), isTrue);
    expect(isReadCommand('push now'), isFalse);
  });
}
