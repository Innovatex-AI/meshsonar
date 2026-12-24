// A pretend companion radio on the network, for scripts/core_flows.sh: the app in a simulator or emulator connects to it with
// "Connect over Wi-Fi" and nothing goes on the air. It speaks the real companion protocol (test/support/history_radio.dart).
//
//   dart run tool/standin_radio.dart [port] [empty]
//
// It has the Public channel and one contact, each with a message the phone has not seen. With "empty" the radio has no history,
// so the app has to bring its own messages back. Prints one line per event; core_flows.sh reads them.
// The firmware name ends in "-sim": the app never uploads a drive recorded with such a radio (Companion.isSimulated), so a test drive
// does not reach the real map (Dec 24 2026: two did, as Driver 172 and 173).
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meshsonar/radio/protocol.dart';

import '../test/support/history_radio.dart';

const String friendName = 'Core Friend';
const String waitingChannelText = 'Waiting on the channel';
const String waitingDirectText = 'Waiting direct message';
const String liveText = 'Live direct message';

Future<void> main(List<String> args) async {
  final port = args.isEmpty ? 5077 : int.parse(args.first);
  final empty = args.contains('empty');
  final friend = Uint8List.fromList([for (var i = 0; i < 32; i++) i + 1]);
  final radio = HistoryRadio(firmware: 'v1.19.0-ms2.4.3-sim')
    ..channels[0] = ('Public', base64Decode('izOH6cXN6mrJ5e26oRXNcg=='))
    ..contacts.add((friend, friendName));
  if (!empty) {
    radio
      ..channel(0, 'Core Tester', waitingChannelText, at: nowSecs() - 600)
      ..dm(friend, waitingDirectText, at: nowSecs() - 300);
  }
  final server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
  print('LISTENING $port ${empty ? 'empty' : 'with messages'}');
  await for (final socket in server) {
    print('CONNECTED');
    _serve(radio, socket, friend, live: !empty);
  }
}

void _serve(HistoryRadio radio, Socket socket, Uint8List friend, {required bool live}) {
  final link = radio.connect();
  link.incoming.listen((f) => _answer(socket, f));
  var asked = 0;
  final watch = Timer.periodic(const Duration(milliseconds: 200), (_) {
    for (; asked < radio.asked.length; asked++) {
      print('ASKED ${radio.asked[asked]}');
    }
  });
  if (live) Timer(const Duration(seconds: 20), () => radio.dm(friend, liveText, at: nowSecs()));
  final buffer = <int>[];
  socket.listen((data) {
    buffer.addAll(data);
    while (buffer.length >= 3) {
      final length = buffer[1] | buffer[2] << 8;
      if (buffer.length < 3 + length) break;
      final frame = Uint8List.fromList(buffer.sublist(3, 3 + length));
      buffer.removeRange(0, 3 + length);
      if (frame.isEmpty) continue;
      if (frame[0] == Cmd.sendTxtMsg) print('SENT direct ${utf8.decode(frame.sublist(13), allowMalformed: true)}');
      if (frame[0] == Cmd.sendChannelTxtMsg) print('SENT channel ${utf8.decode(frame.sublist(7), allowMalformed: true)}');
      // What a drive asks of the radio: its channel, the flood scope, and pings that look for repeaters.
      if (frame[0] == Cmd.setChannel && frame.length >= 50) {
        final end = frame.indexOf(0, 2);
        final name = utf8.decode(frame.sublist(2, end < 0 || end > 34 ? 34 : end), allowMalformed: true);
        radio.channels[frame[1]] = (name, Uint8List.fromList(frame.sublist(34, 50)));
        print('CHANNEL ${frame[1]} set');
        _answer(socket, encodeOk());
        continue;
      }
      if (const {Cmd.setFloodScopeKey, Cmd.sendControlData, Cmd.setPathHashMode, Cmd.setOtherParams}.contains(frame[0])) {
        print('COMMAND ${frame[0]}');
        _answer(socket, encodeOk());
        continue;
      }
      unawaited(link.send(frame));
    }
  }, onError: (Object _) {}, onDone: () {
    print('CLOSED');
    watch.cancel();
    unawaited(link.disconnect());
    socket.destroy();
  });
}

void _answer(Socket socket, Uint8List f) => socket.add([0x3E, f.length & 0xFF, f.length >> 8, ...f]);
