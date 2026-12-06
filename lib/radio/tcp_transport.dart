// Wi-Fi (TCP) link to a stock MeshCore companion radio built with the Wi-Fi companion firmware.
//
// The radio listens on a TCP port (5000 by default) and carries the same companion-protocol frames as Bluetooth,
// wrapped the way the USB serial companion wraps them: app to radio `<` + length (uint16, little-endian) + frame;
// radio to app `>` + length + frame. One [ByteTransport.incoming] event is one whole frame, as over Bluetooth.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'radio_api.dart';

/// The port MeshCore's Wi-Fi companion firmware listens on unless it was built with another.
const int meshCoreTcpDefaultPort = 5000;

/// Upper bound on one companion frame; companion frames are far smaller, so a larger length is a bad header.
const int _maxFrame = 1024;

const int _toRadio = 0x3C; // '<'
const int _fromRadio = 0x3E; // '>'

/// Device ids for Wi-Fi radios: `tcp:<host>:<port>`. Saved radios and reconnect keep working because the id carries
/// everything a connect needs.
class TcpRadioAddress {
  final String host;
  final int port;
  const TcpRadioAddress(this.host, [this.port = meshCoreTcpDefaultPort]);

  static const prefix = 'tcp:';

  String get id => '$prefix$host:$port';

  /// Reads `host`, `host:port` or a `tcp:` id. Null when it is not a usable address.
  static TcpRadioAddress? parse(String raw) {
    var s = raw.trim();
    if (s.startsWith(prefix)) s = s.substring(prefix.length);
    if (s.isEmpty || s.contains(' ') || s.contains('/')) return null;
    final i = s.lastIndexOf(':');
    if (i < 0) return TcpRadioAddress(s);
    final host = s.substring(0, i);
    final port = int.tryParse(s.substring(i + 1));
    if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
    return TcpRadioAddress(host, port);
  }

  static bool isTcpId(String id) => id.startsWith(prefix);

  /// What the person sees: the port only when it is not the default.
  String get label => port == meshCoreTcpDefaultPort ? host : '$host:$port';
}

/// Wraps one frame for the radio. Pure, for tests.
Uint8List encodeTcpFrame(Uint8List frame) {
  final out = Uint8List(frame.length + 3);
  out[0] = _toRadio;
  out[1] = frame.length & 0xFF;
  out[2] = (frame.length >> 8) & 0xFF;
  out.setRange(3, out.length, frame);
  return out;
}

/// Splits the radio's byte stream into frames. Bytes that do not start a frame are skipped (the firmware can print a
/// boot banner before it starts framing). Pure, for tests.
class TcpFrameDecoder {
  final _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);

  List<Uint8List> add(List<int> chunk) {
    _buf.add(_pending);
    _buf.add(chunk);
    var b = _buf.takeBytes();
    final frames = <Uint8List>[];
    var i = 0;
    while (true) {
      while (i < b.length && b[i] != _fromRadio) {
        i++;
      }
      if (b.length - i < 3) break;
      final len = b[i + 1] | (b[i + 2] << 8);
      if (len == 0 || len > _maxFrame) {
        i++; // not a real header: resync on the next '>'
        continue;
      }
      if (b.length - i - 3 < len) break;
      frames.add(Uint8List.fromList(b.sublist(i + 3, i + 3 + len)));
      i += 3 + len;
    }
    _pending = Uint8List.fromList(b.sublist(i));
    return frames;
  }
}

class TcpTransport implements ByteTransport {
  final Socket _socket;
  final _frames = StreamController<Uint8List>.broadcast();
  final _decoder = TcpFrameDecoder();
  bool _open = true;

  TcpTransport._(this._socket) {
    _socket.setOption(SocketOption.tcpNoDelay, true);
    _socket.listen(
      (data) {
        for (final f in _decoder.add(data)) {
          _frames.add(f);
        }
      },
      onError: (Object e) => _closeLocal(),
      onDone: _closeLocal,
      cancelOnError: true,
    );
  }

  static Future<TcpTransport> connect(TcpRadioAddress a, {Duration timeout = const Duration(seconds: 6)}) async {
    final s = await Socket.connect(a.host, a.port, timeout: timeout);
    return TcpTransport._(s);
  }

  void _closeLocal() {
    if (!_open) return;
    _open = false;
    if (!_frames.isClosed) _frames.close();
  }

  @override
  Stream<Uint8List> get incoming => _frames.stream;

  @override
  bool get isConnected => _open;

  @override
  Future<void> send(Uint8List frame) async {
    if (!_open) throw StateError('The Wi-Fi link to the radio is closed');
    if (frame.length > _maxFrame) throw FrameTooLongForLink(frame.length, _maxFrame);
    _socket.add(encodeTcpFrame(frame));
    await _socket.flush();
  }

  @override
  Future<void> disconnect() async {
    _closeLocal();
    try {
      await _socket.close();
    } catch (_) {}
    _socket.destroy();
  }
}

/// Sends `tcp:` device ids to a Wi-Fi link and everything else to [bluetooth]. Scanning only finds Bluetooth radios;
/// Wi-Fi radios are added by address on the Connect screen.
class TcpAwareRadioScanner implements RadioScanner {
  final RadioScanner bluetooth;
  final Future<ByteTransport> Function(TcpRadioAddress) tcpConnect;
  TcpAwareRadioScanner(this.bluetooth, {Future<ByteTransport> Function(TcpRadioAddress)? tcpConnect})
      : tcpConnect = tcpConnect ?? TcpTransport.connect;

  @override
  Stream<List<RadioDevice>> scan({Duration timeout = const Duration(seconds: 8)}) => bluetooth.scan(timeout: timeout);

  @override
  Future<ByteTransport> connect(RadioDevice device) {
    if (TcpRadioAddress.isTcpId(device.id)) {
      final a = TcpRadioAddress.parse(device.id);
      if (a == null) throw StateError('Not a Wi-Fi radio address: ${device.id}');
      return tcpConnect(a);
    }
    return bluetooth.connect(device);
  }
}
