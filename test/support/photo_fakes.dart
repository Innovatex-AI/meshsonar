// Fakes for the photo server client tests (HttpCmatClient's photo endpoints, still on the server): a transport that answers
// per contract v1 without a server and a socket ([FakePhotoWire]) for the upload that drains at a set rate on (fake) time,
// stalls or drops on demand. The app no longer sends photos (messaging plan r2, D4); received photo links are plain links.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:meshsonar/core/photo_api.dart';
import 'package:meshsonar/core/photo_wire.dart';

/// A 2x2 opaque PNG (blue), small enough to inline.
final Uint8List tinyPng = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOI6jkBRAwQCgAtXga5P89JmQAAAABJRU5ErkJggg==');

/// The private link of photo id k3Xq9TzA under the golden-vector key (fixed, so tests can predict it).
const privateKeyA = 'AAECAwQFBgcICQoLDA0ODw';
const privateUrlA = 'https://meshsonar.com/e/k3Xq9TzA#$privateKeyA';

const photoUrlA = 'https://meshsonar.com/p/k3Xq9TzA';
const photoUrlB = 'https://meshsonar.com/p/Zz00Aa11';

class FakePhotoTransport implements PhotoTransport {
  PhotoConfig config = const PhotoConfig(enabled: true, e2e: true);
  Object? configError;
  Object? uploadError;
  String nextId = 'k3Xq9TzA';
  Completer<void>? holdUpload;

  /// Holds the answer after the whole body was reported out (the composer then says "Processing…").
  Completer<void>? holdAnswer;
  final uploads = <int>[];
  final uploadedBytes = <List<int>>[];
  final deletes = <String>[];
  final reports = <(String, PhotoReportReason, String?)>[];

  /// The `key` of each report, in order (null = the reporter did not let moderators see the photo).
  final reportKeys = <String?>[];

  /// Private uploads: the whole body, and the headers' width and height.
  final privateBodies = <List<int>>[];
  final privateSizes = <(int, int)>[];
  Object? deleteError;

  @override
  Future<PhotoConfig> photoConfig() async {
    if (configError != null) throw configError!;
    return config;
  }

  @override
  Future<PhotoUploadResult> uploadPhoto(String driverKey, List<int> bytes,
      {String contentType = 'image/jpeg', void Function(int sent, int total)? onProgress, PhotoCancel? cancel}) async {
    uploads.add(bytes.length);
    uploadedBytes.add(bytes);
    onProgress?.call(bytes.length ~/ 2, bytes.length);
    final h = holdUpload;
    if (h != null) {
      await Future.any([h.future, if (cancel != null) cancel.whenCancelled]);
      if (cancel?.cancelled ?? false) throw const PhotoError(PhotoErrorKind.cancelled);
    }
    onProgress?.call(bytes.length, bytes.length);
    final a = holdAnswer;
    if (a != null) {
      await Future.any([a.future, if (cancel != null) cancel.whenCancelled]);
      if (cancel?.cancelled ?? false) throw const PhotoError(PhotoErrorKind.cancelled);
    }
    if (uploadError != null) throw uploadError!;
    final url = 'https://meshsonar.com/p/$nextId';
    return PhotoUploadResult(id: nextId, url: url, thumbUrl: '$url/thumb', fullUrl: '$url/full');
  }

  @override
  Future<PhotoUploadResult> uploadPrivatePhoto(String driverKey, List<int> body,
      {required int width, required int height, void Function(int sent, int total)? onProgress, PhotoCancel? cancel}) async {
    privateBodies.add(body);
    privateSizes.add((width, height));
    onProgress?.call(body.length ~/ 2, body.length);
    final h = holdUpload;
    if (h != null) {
      await Future.any([h.future, if (cancel != null) cancel.whenCancelled]);
      if (cancel?.cancelled ?? false) throw const PhotoError(PhotoErrorKind.cancelled);
    }
    onProgress?.call(body.length, body.length);
    final a = holdAnswer;
    if (a != null) {
      await Future.any([a.future, if (cancel != null) cancel.whenCancelled]);
      if (cancel?.cancelled ?? false) throw const PhotoError(PhotoErrorKind.cancelled);
    }
    if (uploadError != null) throw uploadError!;
    final url = 'https://meshsonar.com/e/$nextId';
    return PhotoUploadResult(id: nextId, url: url, thumbUrl: '$url/thumb', fullUrl: '$url/full');
  }

  @override
  Future<void> deletePhoto(String driverKey, String id) async {
    if (deleteError != null) throw deleteError!;
    deletes.add(id);
  }

  @override
  Future<void> reportPhoto(String id, PhotoReportReason reason, {String? driverKey, String? key}) async {
    reports.add((id, reason, driverKey));
    reportKeys.add(key);
  }
}

/// Answers every photo with one state (per url when set in [byUrl]).
class FakePhotoWire implements PhotoWire {
  int? bytesPerSecond;
  int? stallAfterBytes;
  Object? connectError;
  Object? writeError;
  bool neverAnswer = false;
  Duration answerDelay = Duration.zero;
  PhotoWireResponse Function(FakeWireRequest r) answer = (r) => PhotoWireResponse(201, utf8.encode(jsonEncode({
        'id': 'k3Xq9TzA',
        'url': 'https://meshsonar.com/p/k3Xq9TzA',
        'thumbUrl': 'https://meshsonar.com/p/k3Xq9TzA/thumb',
        'fullUrl': 'https://meshsonar.com/p/k3Xq9TzA/full',
        'w': 2048,
        'h': 1536,
        'bytes': r.body.length,
        'duplicate': false,
      })), headers: const {'content-type': 'application/json'});
  final requests = <FakeWireRequest>[];

  /// Called after each accepted write with the bytes taken so far (to compare with the reported progress).
  void Function(int written)? onWritten;

  @override
  Future<PhotoWireRequest> open(String method, Uri url, Map<String, String> headers, int contentLength) async {
    if (connectError != null) throw connectError!;
    final r = FakeWireRequest(this, method, url, headers, contentLength);
    requests.add(r);
    return r;
  }
}

class FakeWireRequest implements PhotoWireRequest {
  final FakePhotoWire wire;
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final int contentLength;
  final body = <int>[];
  bool aborted = false;
  bool finished = false;
  final Completer<void> _abort = Completer<void>();
  FakeWireRequest(this.wire, this.method, this.url, this.headers, this.contentLength);

  Future<void> _hang() async {
    await _abort.future;
    throw const SocketException('connection aborted');
  }

  @override
  Future<void> write(List<int> chunk) async {
    if (aborted) throw const SocketException('connection aborted');
    if (wire.writeError != null) throw wire.writeError!;
    final stall = wire.stallAfterBytes;
    if (stall != null && body.length + chunk.length > stall) return _hang();
    final rate = wire.bytesPerSecond;
    if (rate != null) {
      await Future.any([Future<void>.delayed(Duration(microseconds: chunk.length * 1000000 ~/ rate)), _abort.future]);
      if (aborted) throw const SocketException('connection aborted');
    }
    body.addAll(chunk);
    wire.onWritten?.call(body.length);
  }

  @override
  Future<PhotoWireResponse> finish() async {
    finished = true;
    if (wire.neverAnswer) {
      await _hang();
    }
    if (wire.answerDelay > Duration.zero) await Future.any([Future<void>.delayed(wire.answerDelay), _abort.future]);
    if (aborted) throw const SocketException('connection aborted');
    return wire.answer(this);
  }

  @override
  void abort() {
    aborted = true;
    if (!_abort.isCompleted) _abort.complete();
  }
}
