// Link preview fetcher (messaging plan r2, 4.8 rule 5): https only, limits, manual redirects checked hop by hop, private
// and reserved addresses refused (also by name), the tag reader, non-HTML ignored, timeout, no cookies, a generic
// User-Agent. Runs against a fake HTTP client and a fake name resolver: nothing leaves the machine.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/core/link_preview_fetch.dart';

final public = InternetAddress('93.184.216.34');

class Site {
  final requests = <http.BaseRequest>[];
  final Map<String, http.StreamedResponse Function(http.BaseRequest r)> routes = {};
  Duration delay = Duration.zero;

  http.Client client() => MockClient.streaming((r, body) async {
        requests.add(r);
        if (delay > Duration.zero) await Future<void>.delayed(delay);
        final f = routes[r.url.toString()];
        if (f == null) return http.StreamedResponse(const Stream.empty(), 404);
        return f(r);
      });

  static http.StreamedResponse html(String body, {Map<String, String> headers = const {}}) =>
      http.StreamedResponse(Stream.value(utf8.encode(body)), 200, headers: {'content-type': 'text/html; charset=utf-8', ...headers});
  static http.StreamedResponse redirect(String to) => http.StreamedResponse(const Stream.empty(), 302, headers: {'location': to});
}

void main() {
  late Site site;
  late Map<String, List<InternetAddress>> dns;
  late LinkPreviewFetcher f;

  setUp(() {
    site = Site();
    dns = {'example.com': [public], 'img.example.com': [public], 'a.example.com': [public]};
    f = LinkPreviewFetcher(client: site.client, resolver: (h) async => dns[h] ?? const []);
  });

  test('title order: og:title, then twitter:title, then <title>; picture og:image then twitter:image', () {
    final base = Uri.parse('https://example.com/a');
    expect(parseLinkMeta('<meta property="og:title" content="OG"><meta name="twitter:title" content="TW"><title>T</title>', base).title, 'OG');
    expect(parseLinkMeta('<meta name="twitter:title" content="TW"><title>T</title>', base).title, 'TW');
    expect(parseLinkMeta('<title>\n  Plain &amp; simple </title>', base).title, 'Plain & simple');
    expect(parseLinkMeta('<meta content="/p.jpg" property="og:image"><meta name="twitter:image" content="https://x/t.jpg">', base).imageUrl, 'https://example.com/p.jpg');
    expect(parseLinkMeta('<meta name="twitter:image" content="https://x/t.jpg">', base).imageUrl, 'https://x/t.jpg');
  });

  test('an http link is fetched as https; other schemes and links with a login are never fetched', () async {
    site.routes['https://example.com/a'] = (_) => Site.html('<title>Hi</title>');
    final p = await f.fetch('http://example.com/a');
    expect(p.title, 'Hi');
    expect(site.requests.single.url.scheme, 'https');
    expect(previewableUri('ftp://example.com/x'), isNull);
    expect(previewableUri('https://user:pw@example.com/x'), isNull);
    expect(previewableUri('meshcore://contact/add?x'), isNull);
  });

  test('the request carries a generic User-Agent and no cookie, also on a second request', () async {
    site.routes['https://example.com/a'] = (_) => Site.html('<title>Hi</title>', headers: {'set-cookie': 'id=42'});
    await f.fetch('https://example.com/a');
    await f.fetch('https://example.com/a');
    for (final r in site.requests) {
      expect(r.headers['User-Agent'], linkPreviewUserAgent);
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('cookie')));
    }
    expect(linkPreviewUserAgent, isNot(contains(RegExp('iPhone|Android|MeshSonar|Dart|[0-9]+\\.[0-9]+\\.[0-9]+'))));
  });

  test('the page is read up to 512 KB; a title past that is not seen', () async {
    final pad = 'x' * (linkPreviewPageMaxBytes + 10);
    site.routes['https://example.com/big'] = (_) => Site.html('<html>$pad<title>Late</title>');
    await expectLater(f.fetch('https://example.com/big'), throwsA(isA<LinkPreviewRefused>()));
    site.routes['https://example.com/ok'] = (_) => Site.html('<title>Early</title>$pad');
    expect((await f.fetch('https://example.com/ok')).title, 'Early');
  });

  test('a picture over 2 MB is refused (the card has no picture); a small one is kept', () async {
    site.routes['https://example.com/a'] = (_) => Site.html('<meta property="og:image" content="https://img.example.com/big.jpg"><title>A</title>');
    site.routes['https://img.example.com/big.jpg'] =
        (_) => http.StreamedResponse(Stream.value(List.filled(linkPreviewImageMaxBytes + 1, 1)), 200, headers: {'content-type': 'image/jpeg'});
    expect((await f.fetch('https://example.com/a')).image, isNull);
    site.routes['https://example.com/b'] = (_) => Site.html('<meta property="og:image" content="https://img.example.com/s.png"><title>B</title>');
    site.routes['https://img.example.com/s.png'] = (_) => http.StreamedResponse(Stream.value([1, 2, 3]), 200, headers: {'content-type': 'image/png'});
    expect((await f.fetch('https://example.com/b')).image, [1, 2, 3]);
  });

  test('5 redirects are followed; 6 are refused', () async {
    for (var i = 0; i < 5; i++) {
      site.routes['https://example.com/r$i'] = (_) => Site.redirect('/r${i + 1}');
    }
    site.routes['https://example.com/r5'] = (_) => Site.html('<title>End</title>');
    expect((await f.fetch('https://example.com/r0')).title, 'End');
    site.routes['https://example.com/r5'] = (_) => Site.redirect('/r6');
    site.routes['https://example.com/r6'] = (_) => Site.html('<title>Too far</title>');
    await expectLater(f.fetch('https://example.com/r0'), throwsA(isA<LinkPreviewRefused>()));
  });

  test('a redirect to a private, loopback, link-local or reserved address is refused before it is followed', () async {
    for (final to in ['https://127.0.0.1/x', 'https://10.0.0.1/x', 'https://192.168.1.1/x', 'https://169.254.169.254/latest', 'https://[::1]/x', 'https://172.20.0.1/']) {
      site.requests.clear();
      site.routes['https://example.com/go'] = (_) => Site.redirect(to);
      await expectLater(f.fetch('https://example.com/go'), throwsA(isA<LinkPreviewRefused>()), reason: to);
      expect(site.requests.map((r) => r.url.toString()), ['https://example.com/go'], reason: 'never asked $to');
    }
  });

  test('a name that resolves to a private address is refused; a name that does not resolve is refused', () async {
    dns['inside.example.com'] = [InternetAddress('192.168.0.10')];
    dns['mixed.example.com'] = [public, InternetAddress('10.1.1.1')];
    for (final u in ['https://inside.example.com/', 'https://mixed.example.com/', 'https://nowhere.example.com/']) {
      await expectLater(f.fetch(u), throwsA(isA<LinkPreviewRefused>()), reason: u);
    }
    expect(site.requests, isEmpty);
  });

  test('IPv6 and mapped addresses are judged too', () {
    expect(isBlockedAddress(InternetAddress('fc00::1')), isTrue);
    expect(isBlockedAddress(InternetAddress('fe80::1')), isTrue);
    expect(isBlockedAddress(InternetAddress('::ffff:10.0.0.1')), isTrue);
    expect(isBlockedAddress(InternetAddress('2001:db8::1')), isTrue);
    expect(isBlockedAddress(InternetAddress('2606:4700::1111')), isFalse);
    expect(isBlockedAddress(InternetAddress('100.64.1.1')), isTrue);
    expect(isBlockedAddress(InternetAddress('8.8.8.8')), isFalse);
  });

  test('something that is not a web page gives no card', () async {
    site.routes['https://example.com/f.pdf'] = (_) => http.StreamedResponse(Stream.value([1]), 200, headers: {'content-type': 'application/pdf'});
    await expectLater(f.fetch('https://example.com/f.pdf'), throwsA(isA<LinkPreviewRefused>()));
  });

  test('a page that does not answer in 5 seconds gives no card', () async {
    site.delay = const Duration(seconds: 6);
    site.routes['https://example.com/slow'] = (_) => Site.html('<title>Slow</title>');
    await expectLater(f.fetch('https://example.com/slow'), throwsA(isA<TimeoutException>()));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('at most 3 fetches at a time', () async {
    site.delay = const Duration(milliseconds: 50);
    var inFlight = 0, peak = 0;
    final client = site.client;
    f = LinkPreviewFetcher(
      client: () => MockClient.streaming((r, b) async {
        inFlight++;
        peak = peak < inFlight ? inFlight : peak;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        inFlight--;
        return Site.html('<title>x</title>');
      }),
      resolver: (h) async => [public],
    );
    expect(client, isNotNull);
    await Future.wait([for (var i = 0; i < 8; i++) f.fetch('https://example.com/$i')]);
    expect(peak, lessThanOrEqualTo(linkPreviewMaxConcurrent));
  });
}
