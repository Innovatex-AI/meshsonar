// Where a link the system hands the app goes (docs/LINKS.md).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/link_gate.dart';

void main() {
  final site = Uri.parse('https://meshsonar.com/nodes/${'fe' * 32}?region=cmh');
  var now = DateTime(2026, 12, 26, 21);
  late List<Uri> browser;
  LinkGate gate({required bool mac, bool opens = true}) => LinkGate(
      onMac: () async => mac,
      openInBrowser: (u) async {
        browser.add(u);
        return opens;
      },
      clock: () => now);
  setUp(() => browser = []);

  test('on a Mac a website link goes to the browser', () async {
    expect(await gate(mac: true).admit(site), isFalse);
    expect(browser, [site]);
  });

  test('on a phone it opens in the app', () async {
    expect(await gate(mac: false).admit(site), isTrue);
    expect(browser, isEmpty);
  });

  test('on a Mac the app keeps its own meshsonar:// and meshcore:// links', () async {
    for (final u in ['meshsonar://plan#abc', 'meshcore://contact/add?name=Bea']) {
      expect(await gate(mac: true).admit(Uri.parse(u)), isTrue);
    }
    expect(browser, isEmpty);
  });

  test('a link that comes straight back, or that no browser takes, opens in the app', () async {
    final g = gate(mac: true);
    expect(await g.admit(site), isFalse);
    now = now.add(const Duration(seconds: 2));
    expect(await g.admit(site), isTrue);
    now = now.add(const Duration(seconds: 20));
    expect(await g.admit(site), isFalse, reason: 'clicked again later');
    expect(await gate(mac: true, opens: false).admit(site), isTrue);
  });
}
