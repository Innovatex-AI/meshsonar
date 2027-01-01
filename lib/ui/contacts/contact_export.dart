// Contacts as a text file: one line with the name and one with its meshcore:// link, which every MeshCore app can add.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../design/app_surfaces.dart';

/// The file's text for [list].
String contactsExportText(ContactManager m, Iterable<Contact> list) => [
      for (final c in list) ...[c.name, m.linkFor(c), ''],
    ].join('\n');

/// Test seam: hands the file to the system share sheet.
@visibleForTesting
Future<void> Function(String fileName, String text) contactsExportShare = shareTextFile;

Future<void> shareTextFile(String fileName, String text) async {
  final dir = await Directory.systemTemp.createTemp('meshsonar_contact');
  final f = File('${dir.path}${Platform.pathSeparator}$fileName');
  await f.writeAsString(text);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
}

Future<void> exportContacts(BuildContext context, ContactManager m, List<Contact> list) async {
  if (list.isEmpty) {
    showAppToast(context, 'There is nobody to export.');
    return;
  }
  try {
    await contactsExportShare('contacts.txt', contactsExportText(m, list));
  } catch (_) {
    if (context.mounted) showAppToast(context, 'The file could not be shared.', kind: AppToastKind.error);
  }
}
