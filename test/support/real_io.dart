import 'package:flutter_test/flutter_test.dart';

/// Waits in real time for work that runs outside the test's fake clock (file writes, PDF and font loading,
/// the store's isolate) until [done] holds, pumping between real-time slices so its callbacks land.
///
/// A fixed number of slices (for example 100 x 10 ms, about 1 s) runs out on a loaded machine and the test
/// fails while the app is still working. [timeout] is a ceiling, not a delay: the wait ends as soon as [done].
Future<void> waitForRealIo(WidgetTester tester, bool Function() done,
    {Duration timeout = const Duration(seconds: 30), Duration slice = const Duration(milliseconds: 20), Duration? pump}) async {
  final deadline = DateTime.now().add(timeout);
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(slice));
    await tester.pump(pump);
  }
}
