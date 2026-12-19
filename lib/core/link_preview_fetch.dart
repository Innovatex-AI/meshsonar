// Link preview fetcher (messaging plan r2, 4.8 rule 5; MeshCore One LinkPreviewService+Scrape, URLSafetyChecker and
// RedirectSafetyDelegate, re-implemented, no code copied). Pure Dart: no Flutter imports.
//
// Only runs when the person turned "Show link previews" on (it is off by default). The phone fetches the page itself, over
// its own internet connection, so:
//   * https only; an http link is fetched as https;
//   * no cookies, no stored logins, no cache headers; one fixed User-Agent with no user or device detail;
//   * 5 s for the page and 5 s for the picture; the page is read up to 512 KB; a picture over 2 MB is refused;
//   * at most 5 redirects, followed by hand so every hop is checked again;
//   * a host that is, or resolves to, a private, loopback, link-local or reserved address is refused, and so is a name
//     that does not resolve;
//   * at most 3 fetches at a time.
// What is read: the title (og:title, then twitter:title, then <title>) and the picture (og:image family, then
// twitter:image). No description.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// The User-Agent every preview request carries: fixed, no user, device, app version or platform.
const String linkPreviewUserAgent = 'Mozilla/5.0 (compatible; LinkPreview/1.0)';

const Duration linkPreviewPageTimeout = Duration(seconds: 5);
const Duration linkPreviewImageTimeout = Duration(seconds: 5);
const int linkPreviewPageMaxBytes = 512 * 1024;
const int linkPreviewImageMaxBytes = 2 * 1024 * 1024;
const int linkPreviewMaxRedirects = 5;
const int linkPreviewMaxConcurrent = 3;

/// What a page says about itself.
class LinkPageMeta {
  final String? title;
  final String? imageUrl;
  const LinkPageMeta({this.title, this.imageUrl});
}

/// A fetched preview: the page's title and, when there was one, the picture's bytes.
class FetchedPreview {
  final Uri url;
  final String title;
  final Uint8List? image;
  const FetchedPreview({required this.url, required this.title, this.image});
  String get domain => url.host.startsWith('www.') ? url.host.substring(4) : url.host;
}

class LinkPreviewRefused implements Exception {
  final String why;
  const LinkPreviewRefused(this.why);
  @override
  String toString() => 'link preview refused: $why';
}

/// True for an address a preview must never reach: loopback, private (RFC 1918, unique local), link-local, carrier NAT,
/// multicast, unspecified, documentation, benchmarking and other reserved ranges.
bool isBlockedAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    final x = b[0], y = b[1];
    if (x == 0 || x == 10 || x == 127) return true;
    if (x == 100 && y >= 64 && y <= 127) return true; // carrier-grade NAT
    if (x == 169 && y == 254) return true; // link-local (and cloud metadata)
    if (x == 172 && y >= 16 && y <= 31) return true;
    if (x == 192 && y == 168) return true;
    if (x == 192 && y == 0 && (b[2] == 0 || b[2] == 2)) return true; // IETF protocol assignments, TEST-NET-1
    if (x == 198 && (y == 18 || y == 19)) return true; // benchmarking
    if (x == 198 && y == 51 && b[2] == 100) return true; // TEST-NET-2
    if (x == 203 && y == 0 && b[2] == 113) return true; // TEST-NET-3
    if (x >= 224) return true; // multicast, reserved, broadcast
    return false;
  }
  if (a.type == InternetAddressType.IPv6) {
    if (a.isLoopback || a.isLinkLocal || a.isMulticast) return true;
    if (b.every((e) => e == 0)) return true; // ::
    if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 unique local
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) return true; // fec0::/10 site-local
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) return true; // 2001:db8::/32 documentation
    // An IPv4-mapped address (::ffff:a.b.c.d) is judged as the IPv4 address it carries.
    final mapped = b.sublist(0, 10).every((e) => e == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mapped) return isBlockedAddress(InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12)), type: InternetAddressType.IPv4));
    return false;
  }
  return true;
}

/// Looks a host up; the fetcher refuses it when any address is blocked or none is found.
typedef HostResolver = Future<List<InternetAddress>> Function(String host);

Future<List<InternetAddress>> _systemResolve(String host) => InternetAddress.lookup(host);

/// The https form of [url], or null when it is not an http(s) link a preview may follow.
Uri? previewableUri(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null || !u.hasAuthority || u.host.isEmpty) return null;
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  if (u.userInfo.isNotEmpty) return null; // a link with a login in it is never fetched
  final https = Uri(scheme: 'https', host: u.host, port: (u.hasPort && u.port != 80 && u.port != 443) ? u.port : null, path: u.path, query: u.hasQuery ? u.query : null);
  return https;
}

/// Reads the title and picture from [html] (only the head matters; the whole text is searched for robustness).
LinkPageMeta parseLinkMeta(String html, Uri base) {
  String? meta(List<String> keys) {
    for (final k in keys) {
      final re1 = RegExp('<meta[^>]+(?:property|name)\\s*=\\s*["\']${RegExp.escape(k)}["\'][^>]*?content\\s*=\\s*["\']([^"\']*)["\']', caseSensitive: false);
      final re2 = RegExp('<meta[^>]+content\\s*=\\s*["\']([^"\']*)["\'][^>]*?(?:property|name)\\s*=\\s*["\']${RegExp.escape(k)}["\']', caseSensitive: false);
      final m = re1.firstMatch(html) ?? re2.firstMatch(html);
      final v = m?.group(1)?.trim();
      if (v != null && v.isNotEmpty) return _unescape(v);
    }
    return null;
  }

  var title = meta(['og:title', 'twitter:title']);
  if (title == null) {
    final t = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(html)?.group(1);
    final clean = t == null ? null : _unescape(t.replaceAll(RegExp(r'\s+'), ' ').trim());
    if (clean != null && clean.isNotEmpty) title = clean;
  }
  final image = meta(['og:image:secure_url', 'og:image:url', 'og:image', 'twitter:image', 'twitter:image:src']);
  String? imageUrl;
  if (image != null) {
    final r = Uri.tryParse(image);
    if (r != null) imageUrl = base.resolveUri(r).toString();
  }
  return LinkPageMeta(title: title, imageUrl: imageUrl);
}

String _unescape(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&apos;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ');

class LinkPreviewFetcher {
  /// A new client per request: no cookie jar, no shared connection state. Tests give a fake.
  final http.Client Function() newClient;
  final HostResolver resolve;
  int _running = 0;
  final List<Completer<void>> _waiting = [];

  LinkPreviewFetcher({http.Client Function()? client, HostResolver? resolver})
      : newClient = client ?? http.Client.new,
        resolve = resolver ?? _systemResolve;

  Future<void> _slot() async {
    if (_running < linkPreviewMaxConcurrent) {
      _running++;
      return;
    }
    final c = Completer<void>();
    _waiting.add(c);
    await c.future;
    _running++;
  }

  void _release() {
    _running--;
    if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
  }

  /// Checks that [u] may be fetched: https and a public host. Throws [LinkPreviewRefused].
  Future<void> checkHost(Uri u) async {
    if (u.scheme != 'https') throw const LinkPreviewRefused('not https');
    final literal = InternetAddress.tryParse(u.host);
    final addrs = literal != null ? [literal] : await _lookup(u.host);
    if (addrs.isEmpty) throw const LinkPreviewRefused('the name does not resolve');
    if (addrs.any(isBlockedAddress)) throw const LinkPreviewRefused('a private or reserved address');
  }

  Future<List<InternetAddress>> _lookup(String host) async {
    try {
      return await resolve(host).timeout(linkPreviewPageTimeout);
    } catch (_) {
      return const [];
    }
  }

  /// GET [start] following at most [linkPreviewMaxRedirects] redirects by hand. Returns the final response with its body
  /// read up to [maxBytes] (over that: the page is cut there; a picture is refused).
  Future<({Uri url, http.StreamedResponse res, Uint8List body})> _get(Uri start, {required int maxBytes, required bool refuseOver, required Duration timeout}) async {
    var url = start;
    for (var hop = 0; hop <= linkPreviewMaxRedirects; hop++) {
      await checkHost(url);
      final client = newClient();
      try {
        final req = http.Request('GET', url)
          ..followRedirects = false
          ..headers['User-Agent'] = linkPreviewUserAgent
          ..headers['Accept'] = 'text/html,image/*;q=0.8'
          ..headers['Cache-Control'] = 'no-cache';
        final res = await client.send(req).timeout(timeout);
        if (res.isRedirect || (res.statusCode >= 300 && res.statusCode < 400)) {
          final loc = res.headers['location'];
          await res.stream.drain<void>().catchError((_) {});
          if (loc == null) throw const LinkPreviewRefused('a redirect with no target');
          final next = previewableUri(url.resolve(loc).toString());
          if (next == null) throw const LinkPreviewRefused('a redirect to something that is not a web page');
          url = next;
          continue;
        }
        if (res.statusCode != 200) throw LinkPreviewRefused('HTTP ${res.statusCode}');
        final declared = res.contentLength;
        if (refuseOver && declared != null && declared > maxBytes) throw const LinkPreviewRefused('too large');
        final out = BytesBuilder(copy: false);
        await for (final chunk in res.stream.timeout(timeout)) {
          out.add(chunk);
          if (out.length > maxBytes) {
            if (refuseOver) throw const LinkPreviewRefused('too large');
            break;
          }
        }
        var body = out.takeBytes();
        if (body.length > maxBytes) body = Uint8List.sublistView(body, 0, maxBytes);
        return (url: url, res: res, body: body);
      } finally {
        client.close();
      }
    }
    throw const LinkPreviewRefused('too many redirects');
  }

  /// Fetches the preview of [link]. Throws [LinkPreviewRefused] or a network error; the caller shows nothing then.
  Future<FetchedPreview> fetch(String link) async {
    final start = previewableUri(link);
    if (start == null) throw const LinkPreviewRefused('not a web link');
    await _slot();
    try {
      final page = await _get(start, maxBytes: linkPreviewPageMaxBytes, refuseOver: false, timeout: linkPreviewPageTimeout);
      final type = (page.res.headers['content-type'] ?? '').toLowerCase();
      if (!type.contains('text/html') && !type.contains('application/xhtml')) throw const LinkPreviewRefused('not a web page');
      final html = utf8.decode(page.body, allowMalformed: true);
      final meta = parseLinkMeta(html, page.url);
      final title = meta.title;
      if (title == null || title.isEmpty) throw const LinkPreviewRefused('no title');
      Uint8List? image;
      final img = meta.imageUrl == null ? null : previewableUri(meta.imageUrl!);
      if (img != null) {
        try {
          final r = await _get(img, maxBytes: linkPreviewImageMaxBytes, refuseOver: true, timeout: linkPreviewImageTimeout);
          final it = (r.res.headers['content-type'] ?? '').toLowerCase();
          if (it.startsWith('image/') && r.body.isNotEmpty) image = r.body;
        } catch (_) {
          image = null; // a card without a picture
        }
      }
      return FetchedPreview(url: page.url, title: title.length > 300 ? title.substring(0, 300) : title, image: image);
    } finally {
      _release();
    }
  }
}
