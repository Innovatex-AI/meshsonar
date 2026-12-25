// The command list of the Commands tab: every line it offers can be sent, and typing finds it.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/repeater_commands.dart';

List<String> offers(String typed, {bool room = false}) => [for (final o in commandOffers(typed, room: room)) o.text];

void main() {
  test('every command is listed once with what it does, and none of its own lines is refused', () {
    expect(repeaterCommands.map((c) => '${c.name}/${c.form}').toSet().length, repeaterCommands.length);
    for (final c in repeaterCommands) {
      expect(c.what, isNotEmpty, reason: c.name);
      expect(c.plainLine ?? c.valueLine, isNotNull, reason: c.name);
      if (c.plainLine != null) expect(commandProblem(c.plainLine!), isNull, reason: c.plainLine);
      for (final v in c.values) {
        expect(commandProblem('${c.valueLine}$v'), isNull, reason: '${c.name} $v');
      }
    }
  });

  test('the first commands are ones that can be sent as they are', () {
    for (final l in firstCommands) {
      expect(repeaterCommands.any((c) => c.plainLine == l), isTrue, reason: l);
    }
  });

  test('typing offers what starts with it, then what means it; a value is offered after its command', () {
    expect(offers(''), isEmpty);
    expect(offers('get ra').first, 'get radio');
    expect(offers('power'), contains('get tx'));
    expect(offers('SET REPEAT '), containsAll(['set repeat on', 'set repeat off']));
    expect(offers('set repeat o'), containsAll(['set repeat on', 'set repeat off']));
    expect(offers('zzz'), isEmpty);
    expect(valueHint('set tx '), isNotNull);
    expect(valueHint('get tx'), isNull);
  });

  test('a command of the other kind of node is not offered', () {
    for (final c in repeaterCommands.where((c) => c.on != CommandOn.both)) {
      final line = c.plainLine ?? c.valueLine!;
      final stem = line.trimRight().substring(0, line.trimRight().length - 1);
      expect(offers(stem, room: c.on == CommandOn.repeater), isNot(contains(line)), reason: line);
      expect(offers(stem, room: c.on == CommandOn.room), contains(line), reason: line);
    }
  });

  test('a command is sent in small letters, its value as typed', () {
    expect(tidyCommand(' VEr '), 'ver');
    expect(tidyCommand('Get Name'), 'get name');
    expect(tidyCommand('SET NAME Hill Top'), 'set name Hill Top');
    expect(tidyCommand('Password Ab1'), 'password Ab1');
    expect(tidyCommand('Test'), 'Test');
  });

  test('reads may be repeated, changes may not', () {
    for (final l in ['ver', 'clock', 'neighbors', 'get name', 'region']) {
      expect(isReadCommand(l), isTrue, reason: l);
    }
    for (final l in ['clock sync', 'advert', 'set name x', 'reboot', 'region put x', 'password x', 'neighbor.remove ab']) {
      expect(isReadCommand(l), isFalse, reason: l);
    }
  });
}
