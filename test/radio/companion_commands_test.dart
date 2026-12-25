// The radio's own Console: its command list, and what is offered while typing.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/companion_commands.dart';
import 'package:meshsonar/radio/repeater_commands.dart';
import 'package:meshsonar/radio/tools/device_settings.dart' show blockedCliReason;

List<String> offers(String typed) => [for (final o in commandOffers(typed, room: false, list: companionCommands)) o.text];

void main() {
  test('every command is listed once, and the Console sends each of them', () {
    final lines = [for (final c in companionCommands) ...[?c.plainLine, ?c.valueLine]];
    expect(lines.toSet().length, lines.length);
    for (final l in lines) {
      expect(blockedCliReason('${l}1'), isNull, reason: l);
      if (!l.endsWith(' ')) expect(blockedCliReason(l), isNull, reason: l);
    }
  });

  test('the first commands only read, and are in the list', () {
    for (final f in firstCompanionCommands) {
      expect(companionCommands.any((c) => c.plainLine == f), isTrue, reason: f);
      expect(f.startsWith('set '), isFalse);
    }
  });

  test('typing offers the radio\'s commands and values, none of a repeater\'s', () {
    expect(offers('get wi'), containsAll(['get wifi.status', 'get wifi.ip', 'get wifi.ssid']));
    expect(offers('get wi'), isNot(contains('get wifi.pwd')));
    expect(offers('set buzzer '), containsAll(['set buzzer on', 'set buzzer off']));
    expect(offers('power'), contains('get tx'), reason: 'found by what it means');
    expect(offers('neigh'), isEmpty);
    expect(valueHint('set tx ', list: companionCommands), '1 to 22 dBm');
  });

  test('small letters for the command, the value as typed', () {
    expect(tidyCommand('SET NAME Hill Top', list: companionCommands), 'set name Hill Top');
    expect(tidyCommand('Ver', list: companionCommands), 'ver');
  });
}
