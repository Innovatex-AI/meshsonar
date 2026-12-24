// Waiting while iOS may stop the app in the background. iOS keeps a Bluetooth connect request open for as long as the app
// does not cancel it, and starts the app again for a moment when the radio is back in range. A normal time limit cancels
// the request after some seconds, and then nothing wakes the app until the person opens it: the radio's waiting messages
// came in only then (2026-12-24). So on iOS these limits count only while the app is in front.
// Pure Dart.
import 'dart:async';

import 'app_foreground.dart';

/// [future] with a time limit that counts only while the app is in front. Coming back to the front starts it from zero.
/// With [holdInBackground] false it is a normal [Future.timeout].
Future<T> frontTimeout<T>(Future<T> future, Duration limit, {required bool holdInBackground}) {
  if (!holdInBackground) return future.timeout(limit);
  final out = Completer<T>();
  Timer? timer;
  void onForeground(bool front) {
    timer?.cancel();
    timer = front ? Timer(limit, () => out.isCompleted ? null : out.completeError(TimeoutException('no answer', limit))) : null;
  }

  AppForeground.addListener(onForeground);
  onForeground(AppForeground.inForeground);
  future.then((v) {
    if (!out.isCompleted) out.complete(v);
  }, onError: (Object e, StackTrace s) {
    if (!out.isCompleted) out.completeError(e, s);
  });
  return out.future.whenComplete(() {
    timer?.cancel();
    AppForeground.removeListener(onForeground);
  });
}

/// Waits [d]. With [endInBackground] the wait ends when the app leaves the front, so the next connect request is made
/// before iOS stops the app.
Future<void> frontDelay(Duration d, {required bool endInBackground}) {
  if (!endInBackground || !AppForeground.inForeground) return Future<void>.delayed(d);
  final out = Completer<void>();
  void done() {
    if (!out.isCompleted) out.complete();
  }

  void onForeground(bool front) => front ? null : done();
  final timer = Timer(d, done);
  AppForeground.addListener(onForeground);
  return out.future.whenComplete(() {
    timer.cancel();
    AppForeground.removeListener(onForeground);
  });
}
