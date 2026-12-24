/// The one table of packet type and route words, the same as the website's (src/lib/region/packet-types.ts). Every page, sheet and
/// export reads its words here.
library;

/// MeshCore payload types (header bits 2-5).
const Map<int, String> packetTypeNames = {
  0: 'Request',
  1: 'Response',
  2: 'Direct message',
  3: 'Ack',
  4: 'Announce',
  5: 'Channel message',
  6: 'Channel data',
  7: 'Anonymous request',
  8: 'Path',
  9: 'Trace',
  10: 'Multipart',
  11: 'Control',
  15: 'Raw custom',
};
String packetTypeName(int t) => packetTypeNames[t] ?? 'Type $t';

/// 0 transport flood, 1 flood, 2 direct, 3 transport direct.
const List<String> packetRouteNames = ['Transport flood', 'Flood', 'Direct', 'Transport direct'];
String packetRouteName(int r) => r >= 0 && r < packetRouteNames.length ? packetRouteNames[r] : 'Route $r';
