// RadioQueueWatch: warns when the radio's small offline message queue was close to full.
//
// Facts (firmware 81dbae5, MyMesh.cpp 224-244, design doc B section 3): every DM and channel message is appended to a RAM
// queue that holds 256 on most builds, 128 on some and 16 on the rest, and is NOT readable from the radio. When it is full the oldest
// channel message is evicted, or a new DM is dropped. The phone empties it by draining; while the phone is away (app
// suspended or closed, Bluetooth off) it only fills.
//
// What we can know: how many frames the next drain took out ([MessageSync.onDrained]). MeshSonar Firmware 2.1.1 and later
// holds 256 ([sizeOf]); there a drain near that means nearly full or full. For any other radio the size is unknown, and only a
// drain of exactly one of the sizes MeshCore is built with is a sign that the queue was full. We cannot know how many were already dropped, so
// the wording says "may". This is an after-the-fact estimate; there is no live depth.
import 'package:flutter/foundation.dart';

import '../radio/meshsonar_fw.dart' show MeshSonarFw;

enum QueueRisk { ok, nearFull, overflowLikely }

class RadioQueueWatch extends ChangeNotifier {
  /// Frames the radio holds at most; null = not known.
  int? capacity;
  static const int bigQueue = 256;

  /// The sizes MeshCore is built with (OFFLINE_QUEUE_SIZE).
  static const Set<int> builtSizes = {16, 128, bigQueue};

  /// The queue size of a radio by its firmware version string; null when it cannot be told.
  static int? sizeOf(String? firmware) {
    final v = MeshSonarFw.tryParseStrings(firmware, null)?.msVersionParts;
    if (v == null) return null;
    final (a, b, c) = v;
    return a > 2 || (a == 2 && (b > 1 || (b == 1 && c >= 1))) ? bigQueue : null;
  }

  /// Warn from this share of the capacity (0.75 of 256 = 192).
  final double warnFraction;
  final DateTime Function() _clock;

  QueueRisk _risk = QueueRisk.ok;
  int _frames = 0;
  DateTime? _at;

  RadioQueueWatch({this.capacity, this.warnFraction = 0.75, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  QueueRisk get risk => _risk;
  int get frames => _frames;
  DateTime? get at => _at;

  /// A drain took [n] frames out of the radio.
  void onDrained(int n) {
    final size = capacity;
    final next = switch (size) {
      null => n >= bigQueue || builtSizes.contains(n) ? QueueRisk.overflowLikely : QueueRisk.ok,
      _ when n >= size => QueueRisk.overflowLikely,
      _ when n >= (size * warnFraction).ceil() => QueueRisk.nearFull,
      _ => QueueRisk.ok,
    };
    if (next == QueueRisk.ok) return; // a normal drain never clears an earlier warning: the person dismisses it
    if (_risk == QueueRisk.overflowLikely && next == QueueRisk.nearFull) return;
    _risk = next;
    _frames = n;
    _at = _clock();
    notifyListeners();
  }

  void dismiss() {
    if (_risk == QueueRisk.ok) return;
    _risk = QueueRisk.ok;
    notifyListeners();
  }

  /// Plain words for the Chat tab. Null when there is nothing to say.
  String? get message => switch (_risk) {
        QueueRisk.ok => null,
        QueueRisk.nearFull =>
          'Your radio was holding $_frames waiting messages and keeps only about $capacity. '
              'If you stay away longer, the oldest can be lost. Keep MeshSonar connected.',
        QueueRisk.overflowLikely =>
          'Your radio\'s waiting-message queue was full ($_frames). Some messages sent while you were away may have been '
              'dropped by the radio before they reached this phone.',
      };
}
