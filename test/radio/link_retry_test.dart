import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/link_retry.dart';

void main() {
  Future<String> run(List<Object?> outcomes, {Duration took = const Duration(milliseconds: 200), required void Function(int) count}) {
    var now = DateTime(2026, 12, 26, 20, 52);
    var n = 0;
    return withQuickRetry(() async {
      final o = outcomes[n++];
      count(n);
      now = now.add(took);
      if (o != null) throw o;
      return 'linked';
    }, pause: Duration.zero, clock: () => now);
  }

  test('a connect that fails at once is tried again and links (real Android tablet, 12-26)', () async {
    var n = 0;
    expect(await run([const LinkNotUp('133'), null], count: (c) => n = c), 'linked');
    expect(n, 2);
  });

  test('three quick failures are told', () async {
    var n = 0;
    await expectLater(run(List.filled(5, const LinkNotUp('133')), count: (c) => n = c), throwsA(isA<LinkNotUp>()));
    expect(n, 3);
  });

  test('a radio that is off takes the full wait and is not tried again', () async {
    var n = 0;
    await expectLater(run([const LinkNotUp('off'), null], took: const Duration(seconds: 15), count: (c) => n = c), throwsA(isA<LinkNotUp>()));
    expect(n, 1);
  });

  test('any other failure is told at once', () async {
    var n = 0;
    await expectLater(run([StateError('Not a MeshCore companion'), null], count: (c) => n = c), throwsStateError);
    expect(n, 1);
  });
}
