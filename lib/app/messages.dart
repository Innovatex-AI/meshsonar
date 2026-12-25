// Turns errors into short plain-language messages for people in a car. Never shows stack traces.
import 'dart:async';
import 'dart:io';

import '../core/api.dart';

String friendlyError(Object e, {String action = 'That'}) {
  if (e is CmatException) {
    // The phone's own check, before anything is sent.
    if (e.message == 'no driver key') return 'This phone is not set up yet. Set it up in Settings › Account.';
    switch (e.status) {
      case 401:
        return 'The server doesn\'t know this phone. Set it up again in Settings › Account.';
      case 403:
        return 'The server hasn\'t confirmed this phone yet. Your pings are saved here; check Settings › Account.';
      case 413:
        return 'The server said the upload was too large. Your pings are saved; try again.';
      case 429:
        return 'The server is busy. Your pings are saved; try again in a minute.';
    }
    if (e.status == null) {
      // HttpCmatClient throws network failures and timeouts with no HTTP status.
      return 'Can\'t reach the server. Check your signal; your data is safe on this phone.';
    }
    if (e.status! >= 500) {
      return 'The server had a problem (${e.status}). Your data is safe on this phone; try again later.';
    }
    return e.message.isEmpty ? '$action failed.' : serverSentence(e.message);
  }
  if (e is SocketException || e is HttpException) {
    return 'Can\'t reach the server. Check your signal; your data is safe on this phone.';
  }
  if (e is TimeoutException) {
    return '$action took too long. Try again.';
  }
  if (e is FileSystemException) {
    return 'Couldn\'t save to this device\'s storage (${e.message}).';
  }
  if (e is FormatException) {
    return 'Got an answer we couldn\'t read. Check the server URL in Settings.';
  }
  if (e is StateError) {
    return '$action failed: ${e.message}.';
  }
  final s = e.toString();
  final cleaned = s.startsWith('Exception: ') ? s.substring(11) : s;
  // Keep it to one short line.
  final firstLine = cleaned.split('\n').first;
  return firstLine.length > 160 ? '$action failed.' : '$action failed: $firstLine';
}

/// Why the server did not do something, as a sentence to put after "Could not save.": never the network library's own text.
String serverReason(CmatException e) => switch (e.status) {
      null => 'No connection to the server.',
      429 => 'The server is busy. Try again in a minute.',
      >= 500 => 'The server had a problem. Try again later.',
      _ => serverSentence(e.message),
    };

/// The server's or the client's short error text ("server sent an unreadable answer") as a sentence.
String serverSentence(String m) {
  final s = m.trim();
  if (s.isEmpty) return 'The server refused it.';
  if (RegExp(r'^server (sent|did not return)').hasMatch(s)) return 'The server sent something unreadable.';
  final code = RegExp(r'^server answered (\d+)').firstMatch(s);
  if (code != null) return 'The server answered with an error (${code[1]}).';
  final up = s[0].toUpperCase() + s.substring(1);
  return RegExp(r'[.!?]$').hasMatch(up) ? up : '$up.';
}

/// Shown when a problem report can't be sent for a reason signal will fix; the report stays saved on the phone.
const String reportNotSentMessage = 'Not sent. Your report is saved on this phone; send it when you have signal.';

/// Plain-language text for a problem report the server didn't take.
String friendlyReportError(Object e) {
  if (e is! CmatException) return friendlyError(e, action: 'Sending the report');
  const saved = 'Your report is saved on this phone.';
  return switch (e.status) {
    // 503 is the server's "problem reports are turned off"; other 5xx are outages.
    404 || 503 => 'This server doesn\'t accept problem reports.',
    401 => 'The server doesn\'t know this phone. $saved',
    403 => 'This phone was removed, so it can\'t send reports. $saved',
    429 => 'Too many reports in the last hour. Try again later. $saved',
    413 => 'The report is too large.',
    null || >= 500 => reportNotSentMessage,
    _ => 'The server couldn\'t accept this report as written.',
  };
}

/// Plain-language text for a sync error string coming back in a SyncReport.
String friendlySyncError(String error) {
  final l = error.toLowerCase();
  if (l.contains('no driver key')) {
    return 'This phone is not set up yet, so nothing uploads. See Settings › Account. Pings are kept on this phone.';
  }
  if (l.contains('403') || l.contains('not approved') || l.contains('forbidden')) {
    return 'Upload refused: the server hasn\'t confirmed this phone. Pings are kept on this phone.';
  }
  if (l.contains('401') || l.contains('not recognised') || l.contains('not recognized')) {
    return 'Upload refused: the server doesn\'t know this phone. Pings are kept on this phone.';
  }
  if (l.contains('429') || l.contains('slow down')) {
    return 'The server asked MeshSonar to slow down. Pings are kept on this phone and will upload shortly.';
  }
  if (l.contains('413')) {
    return 'The server refused a ping as too large. Pings are kept on this phone; export the drive to look at it.';
  }
  if (RegExp(r'\b5\d\d\b').hasMatch(l) || l.contains('server had a problem')) {
    return 'The server had a problem. Pings are kept on this phone and will upload next time.';
  }
  if (l.contains('socket') ||
      l.contains('network') ||
      l.contains('connection') ||
      l.contains('host') ||
      l.contains('timed out') ||
      l.contains('secure connection')) {
    return 'Couldn\'t reach the server. Pings are kept on this phone and will upload next time.';
  }
  final firstLine = error.split('\n').first;
  return 'Sync didn\'t finish: ${firstLine.length > 120 ? '${firstLine.substring(0, 120)}…' : firstLine}. Pings are kept on this phone.';
}
