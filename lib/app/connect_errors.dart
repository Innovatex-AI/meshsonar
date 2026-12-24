// Why a radio did not connect, in words, and which advice belongs under it (lib/ui/connect_screen.dart). Pure, for tests.
import 'dart:async';
import 'dart:io' show SocketException;

import '../radio/radio_api.dart' show RadioDevice;
import '../radio/tcp_transport.dart' show TcpRadioAddress;

enum ConnectProblem {
  /// The phone's own Bluetooth: off, not allowed, not there. The words say it all.
  phone,

  /// The radio answered but the pairing failed (wrong PIN, or an old pairing on either side).
  pairing,

  /// No answer: off, out of reach, or taken by another phone or app.
  noAnswer,

  /// It answered and is not a MeshCore companion radio.
  notCompanion,

  /// A Wi-Fi radio that could not be reached.
  wifi,
}

typedef ConnectFailure = ({ConnectProblem problem, String text});

/// The Bluetooth problem of the phone itself in [e], or null. Shared by the scan and the connect.
String? phoneBluetoothProblem(Object e, {required bool android}) {
  final m = e.toString().toLowerCase();
  if (m.contains('location services')) {
    return 'Location is off. Android needs it to find Bluetooth radios: turn it on in Quick Settings.';
  }
  if (m.contains('not supported')) return 'This device has no Bluetooth for radios. Connect over Wi-Fi instead.';
  if (m.contains('permission') || m.contains('unauthorized') || m.contains('not authorized')) {
    return 'MeshSonar is not allowed to use Bluetooth. Allow it in Settings to find your radio.';
  }
  if (RegExp(r'\boff\b|adapter|unavailable').hasMatch(m)) {
    return 'Bluetooth is off. Turn it on in ${android ? 'Quick Settings' : 'Control Center'}.';
  }
  return null;
}

ConnectFailure describeConnectFailure(Object e, RadioDevice device, {required bool android}) {
  final m = e.toString().toLowerCase();
  final name = device.name.isEmpty ? 'the radio' : device.name;
  if (TcpRadioAddress.isTcpId(device.id)) {
    final String why;
    if (e is SocketException && m.contains('host lookup')) {
      why = 'No device has that name on this network.';
    } else if (e is SocketException && m.contains('refused')) {
      why = 'A device is there, but it takes no radio connection. Check the address and port.';
    } else {
      why = 'It did not answer. The radio must be on, on the same Wi-Fi as this phone, and not in use by another app.';
    }
    return (problem: ConnectProblem.wifi, text: 'Couldn\'t connect to $name. $why');
  }
  final phone = phoneBluetoothProblem(e, android: android);
  if (phone != null) return (problem: ConnectProblem.phone, text: phone);
  if (m.contains('not a meshcore companion')) {
    return (problem: ConnectProblem.notCompanion, text: '$name does not run MeshCore companion firmware, so an app cannot use it.');
  }
  if (e is! TimeoutException && RegExp(r'pair|encrypt|authenti|bond|insufficient|radio disconnected|radio not connected').hasMatch(m)) {
    return (problem: ConnectProblem.pairing, text: 'Couldn\'t connect to $name. The Bluetooth pairing failed.');
  }
  return (problem: ConnectProblem.noAnswer, text: 'Couldn\'t connect to $name. It must be on and nearby.');
}
