import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/about_screen.dart';

void main() {
  test('licence paragraphs are joined, paragraph breaks kept, every word kept', () {
    const wrapped = 'Permission is granted to obtain a copy\nof this software.\n\nSecond paragraph\n  stays.';
    final out = unwrapParagraphs(wrapped);
    expect(out, 'Permission is granted to obtain a copy of this software.\n\nSecond paragraph stays.');
    expect(out.split(RegExp(r'\s+')), wrapped.trim().split(RegExp(r'\s+')));
  });

  test('the licence notice is GPL-3.0-or-later with the app store permission', () {
    final out = unwrapParagraphs(licenseNoticeText);
    expect(out, startsWith('GNU General Public License, version 3 or later\n\nCopyright (C) 2026'));
    expect(out, contains('either version 3 of the License, or (at your option) any later version'));
    expect(out, contains('Additional permission (GPL section 7)'));
    expect(out, contains('MIT License'));
  });
}
