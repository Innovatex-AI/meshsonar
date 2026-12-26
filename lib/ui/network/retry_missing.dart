// What a page asks for once when it opens, asked for again until it is there. A page opened without internet otherwise
// stays half empty after the connection is back (Live map: no repeaters, build 164), because nobody asks a second time.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/app_foreground.dart';

mixin RetryMissing<W extends StatefulWidget> on State<W> {
  /// The wait before the second try; it doubles up to [retryMissingMax], so a server that has no such answer is left alone.
  static const Duration retryMissingFirst = Duration(seconds: 10);
  static const Duration retryMissingMax = Duration(minutes: 2);

  final Set<Timer> _retries = {};

  /// Runs [load] now, and again while it answers false. Off screen or behind, the try is skipped, not lost.
  Future<void> untilLoaded(Future<bool> Function() load) => _try(load, retryMissingFirst);

  Future<void> _try(Future<bool> Function() load, Duration wait) async {
    if (await load() || !mounted) return;
    _again(load, wait);
  }

  void _again(Future<bool> Function() load, Duration wait) {
    late final Timer t;
    t = Timer(wait, () {
      _retries.remove(t);
      if (!mounted) return;
      if (!AppForeground.inForeground || !TickerMode.valuesOf(context).enabled) return _again(load, retryMissingFirst);
      final next = wait * 2;
      unawaited(_try(load, next > retryMissingMax ? retryMissingMax : next));
    });
    _retries.add(t);
  }

  @override
  void dispose() {
    for (final t in _retries) {
      t.cancel();
    }
    super.dispose();
  }
}
