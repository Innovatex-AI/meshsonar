// AC-12, static half (spec m1-app-0.4.0 §5): every http(s) host written in lib/ is on the allow-list, and only the
// two HTTP clients (CMAT client, public node map) create an HTTP client. The dynamic half is hosts_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/server_url.dart';
import 'package:path/path.dart' as p;

/// The MeshSonar server's addresses (0.5.0: the default https://meshsonar.com plus the aliases in
/// lib/core/server_url.dart, kept equal to [sameServerHosts] by the test below), the public node map, and
/// our basemap (api.meshsonar.com/basemap) with the OpenFreeMap fallback (tiles.openfreemap.org).
const allowedServerHosts = {'meshsonar.com', 'cmh.meshsonar.com', 'cmh-meshcore.lovable.app'};
/// Named in lib/ only so the app can refuse them; nothing ever connects to these.
const refusedHosts = {'mqtt.meshsonar.com'};
const allowedLiteralHosts = {...allowedServerHosts, 'www.opengis.net', 'map.meshcore.io', 'api.meshsonar.com', 'tiles.openfreemap.org', 'api.meshcore.nz', 'open-meteo.com', 'www.openstreetmap.org', 'opendatacommons.org', 'www.esri.com', 'www.usgs.gov', 'creativecommons.org', 'flasher.meshcore.io', 'protomaps.com', 'openfreemap.org', 'www.gnu.org', 'discord.gg'};
// protomaps.com, openfreemap.org: basemap credit LINKS in the Credits sheet, opened in the browser on tap only (M2).
// www.esri.com, www.usgs.gov (M3 Satellite imagery credit LINKS, on tap only; the imagery itself is fetched from the URLs in the Map Definition, never hard-coded here).
// www.openstreetmap.org, opendatacommons.org, creativecommons.org: the map credit LINKS in the Credits sheet (the (i)
// on the map's credit line), opened in the browser on tap only, like open-meteo.com above (Drive WP2 default decision, HANDOFF 105).
// open-meteo.com: the licence credit LINK for server-side weather, opened in the browser on tap only (About, drive report
// Weather block). The app never contacts Open-Meteo; the server does (stream 7 WP6).
// flasher.meshcore.io: the official MeshCore firmware flasher, a LINK opened in the browser on tap only (Radio settings >
// Firmware, chat plan 4.14); the app never contacts it and never flashes firmware itself.
// api.meshsonar.com: our basemap tiles (core/basemap.dart; plan M2). tiles.openfreemap.org:
// the keyless basemap fallback (OpenFreeMap TileJSON + tiles), contacted only when our tiles fail or the view leaves our extract.
// coverage_v2.dart: the coverage v2 reads (tiles, cell, meta) go to the configured MeshSonar server only (WP5, Nov 8 2026).
// photo_wire.dart: the photo upload's socket (dart:io HttpClient for real per-chunk progress); it only opens the URL
// HttpCmatClient.endpoint('photo-upload') hands it, i.e. the configured MeshSonar server.
// link_preview_fetch.dart: link previews in chat (messaging plan r2, D11): OFF by default; when the person turns them on,
// the page and picture of a link someone put in a message, https only, private addresses refused, no cookies.
// www.opengis.net: the KML 2.2 XML namespace URI written into exported plans (lib/core/plan/plan_export.dart); an XML
// name, never fetched or contacted.
// api.meshcore.nz: read-only MeshCore community radio-preset list (Andy, Oct 21 2026 decision; Radio tab, on tap only).

/// The MQTT broker presets (assets/mqtt/mqtt-presets.json, the website's src/data/mqtt-presets.json): outside sites a
/// person may choose to feed from Settings > Observer. Every one ships OFF and is opt-in per user (observer-everywhere
/// plan section 6); the app connects to one only after the person turns that slot on. They are NOT MeshSonar
/// destinations, so they are listed here explicitly rather than in [allowedLiteralHosts]: a new preset host needs an
/// edit here (a deliberate review), and the scan below fails on any host not in this set.
const allowedMqttPresetHosts = {
  'mqtt-us-v1.letsmesh.net',
  'mqtt-eu-v1.letsmesh.net',
  'mqtt.meshmapper.net',
  'mqtt1.okimesh.org',
  'mqtt2.okimesh.org',
  'mqtt.corecomms.net',
  'us-east.meshomatic.net',
  'mqtt.rflab.io',
  'mqtt.waev.app',
  'mqtt.meshloom.app',
  'mqtt1.meshcore.ca',
  'mqtt2.meshcore.ca',
  'mqtt.chimesh.org',
  'mqtt.meshcore.coloradomesh.org',
  'mqtt-v1.cascadiamesh.org',
  'mqttmc01.bostonme.sh',
  'mcmqtt.jntconnections.com',
  'mqtt.gomesh.dev',
  'mqtt.idahomesh.org',
  'mqtt.meshtexas.org',
  'mqtt.sacmesh.org',
  'mqtt.upst8me.sh',
  'mqtt.wcmesh.com',
  'obs.comchan.net',
  'ntxmesh.dhovin.me',
  'mqtt.bsmesh.de',
  'collector1.dutchmeshcore.nl',
  'collector2.dutchmeshcore.nl',
  'mqtt1.meshcore.cz',
  'meshcore-mqtt.meshat.se',
  'mc-mqtt.meshcore.fi',
  'mqtt.ipnt.uk',
  'mqtt-mc.atvirastinklas.lt',
  'meshcore-mqtt-1.baird.io',
  'mqtt2.eastmesh.au',
};

void main() {
  test('the allow-list matches the alias set, and the default server is one of them', () {
    expect(allowedServerHosts, sameServerHosts);
    expect(retiredServerHosts.difference(sameServerHosts), isEmpty);
    expect(sameServerHosts, contains(Uri.parse(defaultServerUrl).host));
  });

  test('every http(s) host in lib/ is allowed; only cmat_client, repeater_directory and region_repeaters_api make HTTP clients', () {
    final hostRe = RegExp(r'''(?:https?|wss?)://([A-Za-z0-9.-]+)''');
    final clientRe = RegExp(r'''http\.Client\(|HttpClient\(|IOClient\(|http\.(get|post|put|patch|delete|head|read|readBytes)\(''');
    final hosts = <String, String>{};
    final clients = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      // The generated bundled Map Definition is data (the website's definition, incl. hillshade/sprite URLs the app never
      // fetches); the app reads only its basemap tile URL, which is pinned to OurBasemap by test/core/map_definition_test.dart.
      if (f.path.endsWith('map_definition_bundled.g.dart')) continue;
      final src = f.readAsStringSync();
      for (final m in hostRe.allMatches(src)) {
        final host = m.group(1)!.toLowerCase();
        // A dotless name is a doc placeholder (`wss://host/path` in mqtt_transport.dart), never an address; localhost still counts.
        if (!host.contains('.') && host != 'localhost') continue;
        hosts[host] = f.path;
      }
      if (clientRe.hasMatch(src)) clients.add(p.basename(f.path));
    }
    expect(hosts.keys, containsAll(['map.meshcore.io', 'api.meshsonar.com', 'tiles.openfreemap.org']), reason: 'the scan itself works');
    // Hosts the app names only to REFUSE them (never contacted): build 67 O1a refuses our own broker as an MQTT feed
    // (observer-and-data-platform-plan WS-OUT 9). It may appear only in the contract file that refuses it.
    for (final h in refusedHosts) {
      if (hosts.containsKey(h)) expect(hosts[h], 'lib/core/mqtt_contract.dart', reason: '$h is only ever named to refuse it');
    }
    final unknown = {
      for (final e in hosts.entries)
        if (!allowedLiteralHosts.contains(e.key) && !refusedHosts.contains(e.key)) e.key: e.value
    };
    expect(unknown, isEmpty, reason: 'a new host in lib/ needs a spec decision (MeshSonar sends only to its server)');
    // ms_api.dart (build 78): the MeshSonar radio's local Wi-Fi API (lib/core/msradio; brief meshsonar-firmware
    // docs/IOS-BUILDER-PROMPT.md). Its only host is the connected radio's own local address, found at run time and confirmed
    // by the /info key check; it names no host literal (checked by the scan above) and runs only for a MeshSonar radio.
    // radio_downloads.dart (PR #293): the Bluetooth transfer's downloads for a MeshSonar radio, only from the MeshSonar
    // server's firmware tree (https://meshsonar.com/firmware: the map pack catalog and the board's update feed, the same
    // files the radio reads itself), each checked against the catalog's or feed's SHA-256 and size. The screen
    // (ms_ble_transfer_screen.dart) never makes a client; it hands one in only in tests.
    // repeater_watch_api.dart (build 100, My repeaters): quiet-alert sign-up on the app's own MeshSonar server (baseUrl),
    // no host literal.
    // account_sync_api.dart (1.0.29): stars, mutes, units and clock of the person, only to the app's own MeshSonar server (baseUrl), no host literal.
    // live_api.dart (AZ-3.3) opens one client per /v1/stream connection on the region host, as live_stream.dart does for
    // region-live, so a pause really drops the socket.
    expect(clients.difference({'live_api.dart', 'cmat_client.dart', 'repeater_directory.dart', 'region_repeaters_api.dart', 'region_overview_api.dart', 'region_packets_api.dart', 'repeater_detail_api.dart', 'etag_client.dart', 'region_stats_api.dart', 'region_timeline_api.dart', 'coverage_v2.dart', 'live_stream.dart', 'radio_presets.dart', 'repeater_sync.dart', 'tile_source.dart', 'account_sync_api.dart', 'basemap.dart', 'map_definition.dart', 'link_preview_fetch.dart', 'photo_wire.dart', 'ms_api.dart', 'radio_downloads.dart', 'repeater_watch_api.dart', 'wardrive_api.dart'}), isEmpty);
    expect(hosts.keys.where((h) => h.contains('meshmapper')), isEmpty);
  });

  test('every MQTT preset broker host is an explicitly allowed opt-in feed, over TLS WebSocket, with no shared secret', () {
    final j = jsonDecode(File('assets/mqtt/mqtt-presets.json').readAsStringSync()) as Map<String, dynamic>;
    final presets = (j['presets'] as List).cast<Map<String, dynamic>>();
    expect(presets, isNotEmpty, reason: 'the scan itself works');
    final unknown = <String>{};
    for (final pr in presets) {
      final host = (pr['host'] as String).toLowerCase();
      if (!allowedMqttPresetHosts.contains(host)) unknown.add(host);
      expect(pr['port'], isNot(1883), reason: '$host: plain-TCP MQTT is never a preset');
      for (final k in ['password', 'username', 'token', 'secret']) {
        expect(pr.containsKey(k), isFalse, reason: '$host: a preset never carries a shared credential ($k)');
      }
      // Any URL-shaped value inside a preset (a path, a note) must not name another host.
      for (final v in pr.values.whereType<String>()) {
        for (final m in RegExp(r'''(?:https?|wss?|mqtts?)://([A-Za-z0-9.-]+)''').allMatches(v)) {
          if (!allowedMqttPresetHosts.contains(m.group(1)!.toLowerCase())) unknown.add(m.group(1)!);
        }
      }
    }
    expect(unknown, isEmpty, reason: 'a new MQTT preset host needs an explicit, reviewed entry in allowedMqttPresetHosts');
  });

  test('no setting or code path names MeshMapper as a destination', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final code = f
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n')
          .toLowerCase();
      expect(code.contains('also_send') || code.contains('alsosend'), isFalse, reason: f.path);
      expect(RegExp(r'meshmapper[a-z_]*(url|endpoint|upload|send)').hasMatch(code), isFalse, reason: f.path);
    }
  });
}
