import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/connect_errors.dart';
import 'package:meshsonar/radio/radio_api.dart';

void main() {
  const ble = RadioDevice(id: 'aa', name: 'Truck');
  const wifi = RadioDevice(id: 'tcp:192.168.1.40:5000', name: '192.168.1.40');
  ConnectFailure f(Object e, [RadioDevice d = ble]) => describeConnectFailure(e, d, android: true);

  test('a Wi-Fi radio is never described as "the server" or as Bluetooth', () {
    for (final e in [
      const SocketException('Failed host lookup: radio.local'),
      const SocketException('Connection refused'),
      const SocketException('Network is unreachable'),
      const SocketException('Connection timed out'),
      TimeoutException('x'),
    ]) {
      final r = f(e, wifi);
      expect(r.problem, ConnectProblem.wifi);
      expect(r.text, startsWith('Couldn\'t connect to 192.168.1.40. '));
      expect(r.text.toLowerCase(), isNot(contains('server')));
      expect(r.text, isNot(contains('Bluetooth')));
    }
  });

  test('the phone\'s own Bluetooth', () {
    expect(f(StateError('Bluetooth is off')).text, 'Bluetooth is off. Turn it on in Quick Settings.');
    expect(f(StateError('Bluetooth permission denied')).text, contains('not allowed'));
    expect(f(StateError('Location services are off (Android needs them)')).text, startsWith('Location is off.'));
    expect(f(StateError('Bluetooth is not supported on this device')).text, contains('no Bluetooth'));
    expect(f(StateError('Bluetooth is off')).problem, ConnectProblem.phone);
  });

  test('pairing, no answer, and not a companion', () {
    for (final m in ['Encryption is insufficient.', 'Peer removed pairing information', 'Authentication is insufficient', 'Bad state: radio disconnected']) {
      expect(f(Exception(m)).problem, ConnectProblem.pairing, reason: m);
    }
    expect(f(StateError('Could not connect to Truck')), (problem: ConnectProblem.noAnswer, text: 'Couldn\'t connect to Truck. It must be on and nearby.'));
    expect(f(TimeoutException('x')).problem, ConnectProblem.noAnswer);
    expect(f(Exception('GATT 133')).problem, ConnectProblem.noAnswer);
    expect(f(StateError('Not a MeshCore companion (UART service not found)')).problem, ConnectProblem.notCompanion);
  });
}
