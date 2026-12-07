// The screen names Siri sends (ios/Runner/DriveIntents.swift MeshSonarScreen) must all be known to the shell.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/shell/siri_screens.dart';

void main() {
  test('every MeshSonarScreen case in the Swift intents has a destination', () {
    final swift = File('ios/Runner/DriveIntents.swift').readAsStringSync();
    final body = RegExp(r'enum MeshSonarScreen: String, AppEnum \{\s*case ([^}]*?)\n\n', dotAll: true).firstMatch(swift)!.group(1)!;
    final names = body.split(RegExp(r'[,\s]+')).where((w) => w.isNotEmpty && w != 'case').toSet();
    expect(names, isNotEmpty);
    expect(names.difference(siriScreens.keys.toSet()), isEmpty);
    expect(siriScreens.keys.toSet().difference(names), isEmpty);
  });
}
