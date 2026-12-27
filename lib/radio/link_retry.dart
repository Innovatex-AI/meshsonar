// Android gives up on a Bluetooth connect now and then a fraction of a second after it began (GATT status 133), most often right
// after this phone or another one let go of the same radio. The next try works. So a connect that fails that fast is tried again
// before anybody is told; a radio that is off or out of reach takes the full wait and is not tried again here.

/// The radio's link did not come up: the only kind of failure that is tried again.
class LinkNotUp implements Exception {
  final String message;
  const LinkNotUp(this.message);
  @override
  String toString() => message;
}

Future<T> withQuickRetry<T>(
  Future<T> Function() attempt, {
  int tries = 3,
  Duration quick = const Duration(seconds: 4),
  Duration pause = const Duration(milliseconds: 700),
  DateTime Function() clock = DateTime.now,
}) async {
  for (var n = 1;; n++) {
    final began = clock();
    try {
      return await attempt();
    } on LinkNotUp {
      if (n >= tries || clock().difference(began) >= quick) rethrow;
    }
    await Future<void>.delayed(pause);
  }
}
