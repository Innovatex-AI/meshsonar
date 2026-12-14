// Build 77, redesign round 5 (More, Settings): the pieces not covered next to their own rows elsewhere. One Upload choice
// kept in the two old settings (old files read the same), the "set up" note for a phone whose driver key is not made
// yet, More > Radio without "More tools", one name for My radio's settings, "Change radio settings", and What is shared
// saying where drive data goes once.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/ui/settings/data_sharing.dart' show contextDestinationLine;
import 'package:meshsonar/ui/settings/drives_section.dart';
import 'package:meshsonar/ui/settings/settings_index.dart';

import '../fakes.dart';
import '../settings_test_kit.dart';

Finder _inTools(String key) => find.descendant(of: find.byKey(const Key('tools-list')), matching: find.byKey(Key(key)));

void main() {
  test('UploadWhen reads the two settings of every older build and writes them back', () {
    expect(UploadWhen.of(const Settings(autoSync: true, syncDuringDrive: true)), UploadWhen.whileDriving);
    expect(UploadWhen.of(const Settings(autoSync: true, syncDuringDrive: false)), UploadWhen.atEnd);
    expect(UploadWhen.of(const Settings(autoSync: false, syncDuringDrive: true)), UploadWhen.manual);
    expect(UploadWhen.of(const Settings(autoSync: false, syncDuringDrive: false)), UploadWhen.manual);
    for (final w in UploadWhen.values) {
      expect(UploadWhen.of(w.apply(const Settings())), w);
      final json = w.apply(const Settings()).toJson();
      expect(UploadWhen.of(Settings.fromJson(json)), w, reason: 'saved and read back');
    }
    expect(UploadWhen.manual.label, 'Only when I tap Upload', reason: 'decision 9: Upload, not Sync');
  });

  testWidgets('a phone whose driver key is not made yet says so on Tools > Drives and in Uploads (O5)', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    h.settings.autoKeyOn = true;
    h.client.requestError = Exception('offline'); // the automatic key cannot be made (no network at first launch)
    await h.pumpApp(tester);
    await tester.pumpAndSettle();
    expect(h.state.hasKey, isFalse);
    expect(uploadSetupNote(h.state), 'Will upload when this phone is set up.');
    await tapShellTab(tester, 'Tools');
    await tester.pumpAndSettle();
    expect(find.descendant(of: _inTools('tools-drives'), matching: find.text('Will upload when this phone is set up.')), findsOneWidget);

    // A person who removed their key (autoKey off) is not "being set up": no note.
    await h.state.updateSettings(h.state.settings.copyWith(autoKey: false));
    await tester.pumpAndSettle();
    expect(uploadSetupNote(h.state), isNull);
    expect(find.descendant(of: _inTools('tools-drives'), matching: find.text('Your saved drives and reports')), findsOneWidget);
  });

  testWidgets('Settings > Radio (app overhaul): one way into the radio\'s settings, the region preset read-only beside it, no loops', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openSettingsTab(tester);
    await showSetting(tester, 'radio-settings-link');
    expect(find.descendant(of: find.byKey(const Key('radio-settings-link')), matching: find.text('Radio settings')), findsOneWidget);
    for (final gone in ['radio-setup-link', 'device-settings-link', 'radio-tab-link', 'antenna-group', 'antenna-none']) {
      expect(find.byKey(Key(gone), skipOffstage: false), findsNothing, reason: gone);
    }
    for (final old in ['Set up my radio', 'Device settings', 'Compare with region preset', 'More tools', 'Radio details']) {
      expect(find.text(old, skipOffstage: false), findsNothing, reason: old);
    }
    await showSetting(tester, 'radio-region-preset');
    expect(find.byKey(const Key('radio-region-preset')), findsOneWidget);
    // Old links still land on the new rows.
    expect(settingsEntry('radio-setup').id, 'radio-settings');
    expect(settingsEntry('device-settings').id, 'radio-settings');
    expect(settingsEntry('radio-tab').id, 'region-preset');
    expect(settingsEntry('antenna').id, 'radio-settings');
    await tester.tap(find.byKey(const Key('radio-settings-link')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Radio settings')), findsOneWidget);
  });

  testWidgets('What is shared says where drive data goes once, at the top; the rows keep one line of their own (S8)', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.pumpApp(tester);
    await openSettingsTab(tester);
    await openSettingsPageRow(tester, 'sharing');
    final where = contextDestinationLine(h.state);
    expect(tester.widget<Text>(find.byKey(const Key('settings-page-help'))).data, contains(where));
    expect(find.descendant(of: find.byKey(const Key('settings-page-sharing')), matching: find.textContaining(where)), findsOneWidget,
        reason: 'said once on the page, not under every switch');
  });
}
