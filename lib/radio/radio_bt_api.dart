// A MeshSonar radio's own settings over the Bluetooth companion link (MeshSonar radios only; MeshSonarFw): the same paths,
// form fields and JSON answers as its local web server (lib/core/msradio/ms_api.dart), so no Wi-Fi is needed. The link is
// already paired with the radio's PIN, so there is no token. All fields little-endian.
//
// App -> radio  0xF4 API_REQ   u8 id, u8 part (from 0), u8 parts, bytes. The parts joined: "GET /status" or
//                              "POST /settings", a newline, the form body.
// Radio -> app  0xFC API_RESP  u8 id, u8 part, u8 parts, bytes. The parts joined: u16 HTTP status, the JSON body.
//
// One request at a time (MsSerialQueue). A radio without this answers ERR(UNSUPPORTED_CMD): [RadioBtApiRefused], once per
// link, and the app goes on over Wi-Fi. Pure Dart: no Flutter imports.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

abstract final class BtApiCode {
  static const int request = 0xF4;
  static const int response = 0xFC;
}

const int _head = 4;

/// The largest frame either side writes (the companion link's own is 176; older radios take 172).
const int btApiMaxFrame = 172;

/// The frames of one request.
List<Uint8List> encodeBtApiRequest(int id, String text) => _split(BtApiCode.request, id, utf8.encode(text));

/// The frames of one answer (the pretend radio and tests).
List<Uint8List> encodeBtApiResponse(int id, int status, List<int> body) =>
    _split(BtApiCode.response, id, [status & 0xff, status >> 8, ...body]);

List<Uint8List> _split(int code, int id, List<int> bytes) {
  const room = btApiMaxFrame - _head;
  final parts = math.max(1, (bytes.length + room - 1) ~/ room);
  if (parts > 255) throw ArgumentError('too long for the Bluetooth link: ${bytes.length} bytes');
  return [
    for (var i = 0; i < parts; i++)
      Uint8List.fromList([code, id & 0xff, i, parts, ...bytes.sublist(i * room, math.min(bytes.length, (i + 1) * room))]),
  ];
}

/// Joins the parts of one message, in any order; a repeated part counts once.
class BtApiJoiner {
  final int code;
  int? _id;
  List<Uint8List?> _parts = const [];
  BtApiJoiner(this.code);

  /// Takes a frame; the id and the joined bytes once every part is there, else null.
  ({int id, Uint8List bytes})? take(Uint8List f) {
    if (f.length < _head || f[0] != code || f[3] == 0 || f[2] >= f[3]) return null;
    if (_id != f[1] || _parts.length != f[3]) {
      _id = f[1];
      _parts = List<Uint8List?>.filled(f[3], null);
    }
    _parts[f[2]] = Uint8List.sublistView(f, _head);
    if (_parts.any((p) => p == null)) return null;
    final b = BytesBuilder();
    for (final p in _parts) {
      b.add(p!);
    }
    _id = null;
    _parts = const [];
    return (id: f[1], bytes: b.takeBytes());
  }
}

/// This radio's firmware has no settings over Bluetooth.
class RadioBtApiRefused implements Exception {
  const RadioBtApiRefused();
}

class RadioBtApi {
  /// Writes one frame without waiting for a reply (MeshCoreCompanionLink.sendNoReply).
  final Future<void> Function(Uint8List frame) write;

  /// The radio's push frames (MeshCoreCompanionLink.rawPushes).
  final Stream<Uint8List> pushes;

  /// Codes of MeshSonar commands the radio does not know (MeshCoreCompanionLink.refusedCommands).
  final Stream<int> refusals;
  final Duration timeout;

  RadioBtApi({required this.write, required this.pushes, required this.refusals, this.timeout = const Duration(seconds: 8)});

  int _id = 0;
  bool _refused = false;
  Future<void> _tail = Future<void>.value();

  /// The radio said it does not know these requests.
  bool get refused => _refused;

  /// One request; the HTTP status and the body. Throws [RadioBtApiRefused], or [TimeoutException] without an answer.
  Future<(int, Uint8List)> call(String method, String path, [String body = '']) {
    final answer = _tail.then((_) => _call(method, path, body));
    _tail = answer.then<void>((_) {}, onError: (_) {});
    return answer;
  }

  Future<(int, Uint8List)> _call(String method, String path, String body) async {
    if (_refused) throw const RadioBtApiRefused();
    final id = _id = (_id + 1) & 0xff;
    final join = BtApiJoiner(BtApiCode.response);
    final done = Completer<(int, Uint8List)>();
    final sub = pushes.listen((f) {
      final m = join.take(f);
      if (m == null || m.id != id || m.bytes.length < 2 || done.isCompleted) return;
      done.complete((m.bytes[0] | m.bytes[1] << 8, Uint8List.sublistView(m.bytes, 2)));
    }, onDone: () {
      if (!done.isCompleted) done.completeError(StateError('radio disconnected'));
    });
    final no = refusals.where((c) => c == BtApiCode.request).listen((_) {
      _refused = true;
      if (!done.isCompleted) done.completeError(const RadioBtApiRefused());
    });
    try {
      unawaited(done.future.then((_) {}, onError: (_) {})); // a refusal may come while the parts are still being written
      for (final f in encodeBtApiRequest(id, '$method $path\n$body')) {
        if (_refused) break;
        await write(f);
      }
      // Counted from here: right after a connect the parts wait their turn behind the contacts and the waiting messages.
      return await done.future.timeout(timeout);
    } finally {
      unawaited(sub.cancel());
      unawaited(no.cancel());
    }
  }
}
