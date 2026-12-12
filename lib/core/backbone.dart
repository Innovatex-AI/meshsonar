// The Backbone view (website `backboneOf`, node-controls.ts; `strandedByAll`, mesh.ts): the busiest repeater-to-repeater links, strongest
// first, until they carry half of all observed link traffic, and the repeaters at their ends ranked by that traffic. A repeater whose loss
// strands part of the mesh (over the WHOLE link graph) has no backup. Same rule and numbers as the site's Map Controls > Backbone.
import 'dart:math' as math;

import 'm3_data.dart' show SnrLink;

class BackboneRepeater {
  final String key;
  final String? name;
  final double lat, lon;
  int packets = 0, links = 0;

  /// Nodes cut off if it goes (no backup); null when the mesh routes around it.
  final int? strands;
  BackboneRepeater(this.key, this.name, this.lat, this.lon, this.strands);
}

class Backbone {
  final List<SnrLink> links;
  final List<BackboneRepeater> repeaters;

  /// Packets on every link, and the share (0..1) the backbone links carry.
  final int total;
  final double share;

  /// How many links the whole graph has ("N of M links").
  final int of;
  const Backbone(this.links, this.repeaters, this.total, this.share, this.of);
  static const empty = Backbone([], [], 0, 0, 0);
}

Backbone backboneOf(List<SnrLink> all, {double share = 0.5}) {
  final links = [for (final l in all) if (l.aKey.isNotEmpty && l.bKey.isNotEmpty && l.aKey != l.bKey && l.packets > 0) l];
  if (links.isEmpty) return Backbone.empty;
  final total = links.fold<int>(0, (n, l) => n + l.packets);
  final sorted = [...links]..sort((a, b) => b.packets != a.packets ? b.packets - a.packets : a.aKey.compareTo(b.aKey));
  final keep = <SnrLink>[];
  var carried = 0;
  for (final l in sorted) {
    if (carried >= total * share) break;
    keep.add(l);
    carried += l.packets;
  }
  final nodes = <String>{for (final l in links) ...[l.aKey, l.bKey]}.toList();
  final stranded = strandedByAll(nodes, [for (final l in links) (l.aKey, l.bKey)]);
  final reps = <String, BackboneRepeater>{};
  for (final l in keep) {
    for (final (k, name, lat, lon) in [(l.aKey, l.aName, l.aLat, l.aLon), (l.bKey, l.bName, l.bLat, l.bLon)]) {
      final r = reps.putIfAbsent(k, () => BackboneRepeater(k, name, lat, lon, stranded[k]));
      r.packets += l.packets;
      r.links++;
    }
  }
  final repeaters = reps.values.toList()..sort((a, b) => b.packets != a.packets ? b.packets - a.packets : a.key.compareTo(b.key));
  return Backbone(keep, repeaters, total, carried / total, links.length);
}

/// For every node, how many nodes of the largest component lose it if that node goes (Tarjan articulation points with DFS subtree
/// sizes, iterative). Only nodes with a count above 0. The website's `strandedByAll` (src/lib/mesh.ts), line for line.
Map<String, int> strandedByAll(List<String> nodes, List<(String, String)> edges) {
  final idx = <String, int>{};
  final names = <String>[];
  int id(String k) => idx.putIfAbsent(k, () {
        names.add(k);
        return names.length - 1;
      });
  for (final n in nodes) {
    id(n);
  }
  final ea = <int>[], eb = <int>[];
  for (final (a, b) in edges) {
    final x = id(a), y = id(b);
    if (x != y) {
      ea.add(x);
      eb.add(y);
    }
  }
  final n = names.length;
  final start = List<int>.filled(n + 1, 0);
  for (var i = 0; i < ea.length; i++) {
    start[ea[i] + 1]++;
    start[eb[i] + 1]++;
  }
  for (var i = 0; i < n; i++) {
    start[i + 1] += start[i];
  }
  final fill = start.sublist(0, n), adj = List<int>.filled(start[n], 0);
  for (var i = 0; i < ea.length; i++) {
    adj[fill[ea[i]]++] = eb[i];
    adj[fill[eb[i]]++] = ea[i];
  }
  final disc = List<int>.filled(n, -1), low = List<int>.filled(n, 0), size = List<int>.filled(n, 0), parent = List<int>.filled(n, -1);
  final cut = List<int>.filled(n, 0), big = List<int>.filled(n, 0);
  final ptr = start.sublist(0, n), stack = List<int>.filled(n, 0), root = List<int>.filled(n, 0);
  final compSize = <int>[], compRoot = <int>[];
  var t = 0;
  for (var r = 0; r < n; r++) {
    if (disc[r] != -1) continue;
    var sp = 0;
    stack[sp++] = r;
    disc[r] = low[r] = t++;
    size[r] = 1;
    root[r] = r;
    while (sp > 0) {
      final u = stack[sp - 1];
      if (ptr[u] < start[u + 1]) {
        final v = adj[ptr[u]++];
        if (disc[v] == -1) {
          parent[v] = u;
          root[v] = r;
          disc[v] = low[v] = t++;
          size[v] = 1;
          stack[sp++] = v;
        } else if (v != parent[u] && disc[v] < low[u]) {
          low[u] = disc[v];
        }
      } else {
        sp--;
        final p = parent[u];
        if (p != -1) {
          size[p] += size[u];
          if (low[u] < low[p]) low[p] = low[u];
          if (low[u] >= disc[p]) {
            cut[p] += size[u];
            if (size[u] > big[p]) big[p] = size[u];
          }
        }
      }
    }
    compSize.add(size[r]);
    compRoot.add(r);
  }
  final out = <String, int>{};
  if (compSize.isEmpty) return out;
  var main = 0;
  for (var c = 1; c < compSize.length; c++) {
    if (compSize[c] > compSize[main]) main = c;
  }
  final l = compSize[main];
  var other = 0;
  for (var c = 0; c < compSize.length; c++) {
    if (c != main && compSize[c] > other) other = compSize[c];
  }
  final mainRoot = compRoot[main];
  for (var v = 0; v < n; v++) {
    if (root[v] != mainRoot) continue;
    final rest = l - 1 - cut[v];
    final after = math.max(big[v], math.max(rest, other));
    final s = l - 1 - after;
    if (s > 0) out[names[v]] = s;
  }
  return out;
}
