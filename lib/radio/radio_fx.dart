// MeshSonar radio file transfer over the BLE companion link (MeshSonar radios only; MeshSonarFw): map packs and firmware
// from the app to the radio, the radio's packet log from the radio to the app. The service is
// lib/core/msradio/radio_file_transfer.dart; docs/PROTOCOL.md section 18 "File transfer". All fields little-endian.
//
// App -> radio (first byte is the command, written with MeshCoreCompanionLink.sendNoReply):
//   0xE4 FX_BEGIN  u8 kind (1 map pack, 2 firmware, 3 log download), u32 total_size, u8 sha256[32] (zeros for a download),
//                  u16 chunk_size
//   0xE5 FX_DATA   u32 offset, then the bytes (a frame is at most 170 bytes, so at most 165 bytes of data)
//   0xE6 FX_END    u8 flags (bit 0 = restart after firmware)
//   0xE7 FX_ABORT  (no body)
// Radio -> app (push frames, arrive on MeshCoreCompanionLink.rawPushes):
//   0xEC FX_STATUS u8 kind, u8 state, u32 offset_acked, u32 total, u8 err_code, then an ASCII message
//   0xED FX_DATA   (download) u32 offset, then the bytes
// Pure Dart: no Flutter imports.
import 'dart:convert';
import 'dart:typed_data';

abstract final class FxCmd {
  static const int begin = 0xE4;
  static const int data = 0xE5;
  static const int end = 0xE6;
  static const int abort = 0xE7;
}

abstract final class FxPush {
  static const int status = 0xEC;
  static const int data = 0xED;
  static bool isFx(int code) => code == status || code == data;
}

abstract final class FxKind {
  static const int mapPack = 1;
  static const int firmware = 2;
  static const int log = 3;
}

abstract final class FxState {
  static const int idle = 0;
  static const int ready = 1;
  static const int receiving = 2;
  static const int verifying = 3;
  static const int done = 4;
  static const int error = 5;
}

/// FX_END flags bit 0.
const int fxEndRestart = 0x01;

/// The largest frame the app writes.
const int fxMaxFrame = 170;

/// FX_DATA header: the command byte and the u32 offset.
const int fxDataHeader = 5;

/// The most data bytes in one FX_DATA frame ([fxMaxFrame] less the header).
const int fxMaxChunk = fxMaxFrame - fxDataHeader;

/// The most bytes the app sends beyond the radio's offset_acked.
const int fxWindow = 8 * 1024;

Uint8List encodeFxBegin({required int kind, required int totalSize, List<int>? sha256, int chunkSize = fxMaxChunk}) {
  if (sha256 != null && sha256.length != 32) throw ArgumentError('sha256 must be 32 bytes');
  final b = ByteData(40)
    ..setUint8(0, FxCmd.begin)
    ..setUint8(1, kind)
    ..setUint32(2, totalSize & 0xffffffff, Endian.little)
    ..setUint16(38, chunkSize.clamp(1, fxMaxChunk), Endian.little);
  final u = b.buffer.asUint8List();
  if (sha256 != null) u.setRange(6, 38, sha256);
  return u;
}

Uint8List encodeFxData(int offset, List<int> bytes) {
  if (bytes.length > fxMaxChunk) throw ArgumentError('at most $fxMaxChunk bytes per FX_DATA');
  final u = Uint8List(fxDataHeader + bytes.length);
  ByteData.sublistView(u)
    ..setUint8(0, FxCmd.data)
    ..setUint32(1, offset & 0xffffffff, Endian.little);
  u.setRange(fxDataHeader, u.length, bytes);
  return u;
}

Uint8List encodeFxEnd({bool restart = false}) => Uint8List.fromList([FxCmd.end, restart ? fxEndRestart : 0]);

Uint8List encodeFxAbort() => Uint8List.fromList([FxCmd.abort]);

class FxStatus {
  final int kind, state, offsetAcked, total, errCode;
  final String message;
  const FxStatus({required this.kind, required this.state, required this.offsetAcked, required this.total, this.errCode = 0, this.message = ''});

  bool get isError => state == FxState.error;

  @override
  String toString() => 'FxStatus(kind $kind, state $state, $offsetAcked/$total, err $errCode "$message")';
}

/// One download FX_DATA frame from the radio.
class FxDownData {
  final int offset;
  final Uint8List bytes;
  const FxDownData(this.offset, this.bytes);
}

/// Decodes a file transfer push; null for any other frame or a short one.
Object? decodeFxPush(Uint8List f) {
  if (f.isEmpty) return null;
  final d = ByteData.sublistView(f);
  switch (f[0]) {
    case FxPush.status:
      if (f.length < 12) return null;
      final msg = f.sublist(12);
      final end = msg.indexOf(0);
      return FxStatus(
        kind: f[1],
        state: f[2],
        offsetAcked: d.getUint32(3, Endian.little),
        total: d.getUint32(7, Endian.little),
        errCode: f[11],
        message: ascii.decode(end < 0 ? msg : msg.sublist(0, end), allowInvalid: true).trim(),
      );
    case FxPush.data:
      if (f.length < fxDataHeader) return null;
      return FxDownData(d.getUint32(1, Endian.little), Uint8List.fromList(f.sublist(fxDataHeader)));
  }
  return null;
}

/// Encoders for the radio's side (tests and the simulator).
Uint8List encodeFxStatus(FxStatus s) {
  final msg = ascii.encode(s.message.replaceAll(RegExp(r'[^\x20-\x7e]'), '?'));
  final u = Uint8List(12 + msg.length);
  ByteData.sublistView(u)
    ..setUint8(0, FxPush.status)
    ..setUint8(1, s.kind)
    ..setUint8(2, s.state)
    ..setUint32(3, s.offsetAcked, Endian.little)
    ..setUint32(7, s.total, Endian.little)
    ..setUint8(11, s.errCode);
  u.setRange(12, u.length, msg);
  return u;
}

Uint8List encodeFxDownData(int offset, List<int> bytes) {
  final u = encodeFxData(offset, bytes);
  u[0] = FxPush.data;
  return u;
}

/// The fields of an FX_BEGIN, decoded (tests and the simulator).
class FxBegin {
  final int kind, totalSize, chunkSize;
  final Uint8List sha256;
  const FxBegin(this.kind, this.totalSize, this.sha256, this.chunkSize);
}

FxBegin? decodeFxBegin(Uint8List f) {
  if (f.length < 40 || f[0] != FxCmd.begin) return null;
  final d = ByteData.sublistView(f);
  return FxBegin(f[1], d.getUint32(2, Endian.little), Uint8List.fromList(f.sublist(6, 38)), d.getUint16(38, Endian.little));
}
