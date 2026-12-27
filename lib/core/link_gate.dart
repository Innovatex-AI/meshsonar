// Links the system hands the app (docs/LINKS.md). On a Mac a website link clicked in another program belongs in the browser, but
// macOS gives it to the iPad app and offers no way to say no, so the gate passes it on to the browser. On a phone every link comes in.
// Pure Dart: no Flutter imports.
import 'network_request.dart' show networkApexHost;

class LinkGate {
  /// True when the app runs on a Mac.
  final Future<bool> Function() onMac;
  final Future<bool> Function(Uri url) openInBrowser;
  final DateTime Function() clock;
  LinkGate({required this.onMac, required this.openInBrowser, this.clock = DateTime.now});

  Uri? _last;
  DateTime? _lastAt;

  /// True: the app opens [u]. False: the browser has it. The same link back within ten seconds means the browser handed it to the
  /// app again: the app keeps it then, so a link can never go round in a circle.
  Future<bool> admit(Uri u) async {
    final host = u.host.toLowerCase();
    if (u.scheme != 'https' && u.scheme != 'http') return true;
    if (host != networkApexHost && !host.endsWith('.$networkApexHost')) return true;
    if (!await onMac()) return true;
    final now = clock(), at = _lastAt;
    if (_last == u && at != null && now.difference(at).abs() < const Duration(seconds: 10)) return true;
    _last = u;
    _lastAt = now;
    return !await openInBrowser(u);
  }
}
