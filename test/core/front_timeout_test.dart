import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/app_foreground.dart';
import 'package:meshsonar/core/front_timeout.dart';

void main() {
  setUp(AppForeground.debugReset);
  tearDown(AppForeground.debugReset);

  test('the limit counts only in front, and from zero after coming back', () {
    fakeAsync((t) {
      Object? error;
      frontTimeout(Completer<int>().future, const Duration(seconds: 20), holdInBackground: true).then((_) {}, onError: (Object e) { error = e; });
      t.elapse(const Duration(seconds: 15));
      AppForeground.set(false);
      t.elapse(const Duration(hours: 3));
      expect(error, isNull);
      AppForeground.set(true);
      t.elapse(const Duration(seconds: 19));
      expect(error, isNull);
      t.elapse(const Duration(seconds: 2));
      expect(error, isA<TimeoutException>());
    });
  });

  test('the radio comes back hours later in the background', () {
    fakeAsync((t) {
      AppForeground.set(false);
      final c = Completer<int>();
      int? got;
      frontTimeout(c.future, const Duration(seconds: 20), holdInBackground: true).then((v) => got = v);
      t.elapse(const Duration(hours: 3));
      c.complete(7);
      t.flushMicrotasks();
      expect(got, 7);
    });
  });

  test('elsewhere it is a normal time limit', () {
    fakeAsync((t) {
      AppForeground.set(false);
      Object? error;
      frontTimeout(Completer<int>().future, const Duration(seconds: 20), holdInBackground: false).then((_) {}, onError: (Object e) { error = e; });
      t.elapse(const Duration(seconds: 21));
      expect(error, isA<TimeoutException>());
    });
  });

  test('a wait between tries ends when the app leaves the front', () {
    fakeAsync((t) {
      var done = 0;
      frontDelay(const Duration(seconds: 60), endInBackground: true).then((_) => done++);
      t.elapse(const Duration(seconds: 1));
      AppForeground.set(false);
      t.flushMicrotasks();
      expect(done, 1);
      frontDelay(const Duration(seconds: 5), endInBackground: true).then((_) => done++);
      t.elapse(const Duration(seconds: 4));
      expect(done, 1, reason: 'already in the background: the normal wait');
      t.elapse(const Duration(seconds: 1));
      expect(done, 2);
    });
  });
}
