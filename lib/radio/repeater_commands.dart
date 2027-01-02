// The commands a MeshCore repeater or room server takes over the air, for the Commands tab: the list to browse, what to offer while the person
// types, and which ones to ask about first. From MeshCore 1.19 (docs/cli_commands.md, CommonCLI.cpp, simple_repeater/MyMesh.cpp).
// The MeshSonar radio firmware has the same list with the same words (src/ui/MSCliCore.cpp): change both together. Pure Dart.
import 'repeater_cli.dart' show maxCliCommandChars;

enum CommandGroup {
  actions('Actions'),
  info('Info'),
  radio('Radio'),
  routing('Routing'),
  adverts('Adverts'),
  access('Access'),
  regions('Regions'),
  gps('GPS'),
  sensors('Sensors'),
  bridge('Bridge'),
  push('Stats push'),
  // The radio's own Console (companion_commands.dart).
  bluetooth('Bluetooth'),
  wifi('Wi-Fi'),
  screen('Screen');

  final String label;
  const CommandGroup(this.label);
}

/// How a command is written: `ver`, `time <value>`, `get x` and `set x <value>`, only one of the two, or `gps` / `gps <value>`.
enum CommandForm { plain, args, getSet, get, set, bare }

enum CommandOn { both, repeater, room }

class RepeaterCommand {
  final String name, what;
  final CommandGroup group;
  final CommandForm form;

  /// What goes after it, in words; null when nothing does.
  final String? value;

  /// The usual values, offered to tap.
  final List<String> values;
  final CommandOn on;
  const RepeaterCommand(this.name, this.what, this.group, this.form, {this.value, this.values = const [], this.on = CommandOn.both});

  /// The line that reads it or runs it as it stands; null when it always needs a value.
  String? get plainLine => switch (form) {
        CommandForm.plain || CommandForm.bare => name,
        CommandForm.getSet || CommandForm.get => 'get $name',
        CommandForm.args || CommandForm.set => null,
      };

  /// The line up to its value, with a space at the end; null when it takes none.
  String? get valueLine => switch (form) {
        CommandForm.args || CommandForm.bare => '$name ',
        CommandForm.getSet || CommandForm.set => 'set $name ',
        CommandForm.plain || CommandForm.get => null,
      };

  bool isFor({required bool room}) => on == CommandOn.both || (on == CommandOn.room) == room;
}

const List<RepeaterCommand> repeaterCommands = [
  RepeaterCommand('advert', 'Flood advert', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('advert.zerohop', 'Zero-hop advert', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('clock', 'Its time (UTC)', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('clock sync', 'Set its clock from this radio', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('time', 'Set its clock by hand', CommandGroup.actions, CommandForm.args, value: 'seconds since 1970 (UTC)'),
  RepeaterCommand('neighbors', 'Repeaters it hears', CommandGroup.actions, CommandForm.plain, on: CommandOn.repeater),
  RepeaterCommand('discover.neighbors', 'Look for repeaters near it', CommandGroup.actions, CommandForm.plain, on: CommandOn.repeater),
  RepeaterCommand('neighbor.remove', 'Take one off its list', CommandGroup.actions, CommandForm.args, value: 'start of the key', on: CommandOn.repeater),
  RepeaterCommand('room.post', 'Post as the room', CommandGroup.actions, CommandForm.args, value: 'the text', on: CommandOn.room),
  RepeaterCommand('clear stats', 'Counters back to zero', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('log start', 'Start its packet log', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('log stop', 'Stop its packet log', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('log erase', 'Erase its packet log', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('start ota', 'Update over its own Wi-Fi', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('reboot', 'Restart it', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('clkreboot', 'Reset its clock and restart', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('poweroff', 'Turn it off', CommandGroup.actions, CommandForm.plain),
  RepeaterCommand('ver', 'Firmware version', CommandGroup.info, CommandForm.plain),
  RepeaterCommand('board', 'Hardware', CommandGroup.info, CommandForm.plain),
  RepeaterCommand('name', 'Name', CommandGroup.info, CommandForm.getSet, value: 'the new name'),
  RepeaterCommand('role', 'Role', CommandGroup.info, CommandForm.get),
  RepeaterCommand('public.key', 'Public key', CommandGroup.info, CommandForm.get),
  RepeaterCommand('owner.info', 'Owner info', CommandGroup.info, CommandForm.getSet, value: 'the text'),
  RepeaterCommand('lat', 'Latitude', CommandGroup.info, CommandForm.getSet, value: 'degrees'),
  RepeaterCommand('lon', 'Longitude', CommandGroup.info, CommandForm.getSet, value: 'degrees'),
  RepeaterCommand('powersaving', 'Sleep between packets', CommandGroup.info, CommandForm.bare, value: 'on or off', values: ['on', 'off'], on: CommandOn.repeater),
  RepeaterCommand('adc.multiplier', 'Battery reading correction', CommandGroup.info, CommandForm.getSet, value: '0 to 10'),
  RepeaterCommand('pwrmgt.support', 'Power management', CommandGroup.info, CommandForm.get),
  RepeaterCommand('pwrmgt.source', 'Power source', CommandGroup.info, CommandForm.get),
  RepeaterCommand('pwrmgt.bootreason', 'Why it last restarted', CommandGroup.info, CommandForm.get),
  RepeaterCommand('pwrmgt.bootmv', 'Battery at start', CommandGroup.info, CommandForm.get),
  RepeaterCommand('bootloader.ver', 'Bootloader (nRF52)', CommandGroup.info, CommandForm.get),
  RepeaterCommand('eth.status', 'Ethernet', CommandGroup.info, CommandForm.plain),
  RepeaterCommand('radio', 'Frequency, bandwidth, SF, CR', CommandGroup.radio, CommandForm.getSet, value: 'MHz,kHz,SF,CR like 910.525,62.5,7,5', values: ['910.525,62.5,7,5']),
  RepeaterCommand('tempradio', 'Try radio settings for a while', CommandGroup.radio, CommandForm.args, value: 'MHz,kHz,SF,CR,minutes'),
  RepeaterCommand('freq', 'Frequency', CommandGroup.radio, CommandForm.get),
  RepeaterCommand('tx', 'Transmit power', CommandGroup.radio, CommandForm.getSet, value: '1 to 22 dBm', values: ['22', '20', '17', '14', '10']),
  RepeaterCommand('radio.rxgain', 'RX boosted gain', CommandGroup.radio, CommandForm.getSet, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('radio.fem.rxgain', 'Receive amplifier', CommandGroup.radio, CommandForm.getSet, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('radio.fem.txgain', 'Transmit amplifier', CommandGroup.radio, CommandForm.getSet, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('dutycycle', 'Duty cycle limit', CommandGroup.radio, CommandForm.getSet, value: '1 to 100 %', values: ['100', '50', '10', '1']),
  RepeaterCommand('af', 'Airtime factor', CommandGroup.radio, CommandForm.getSet, value: '0 to 9'),
  RepeaterCommand('int.thresh', 'Interference threshold', CommandGroup.radio, CommandForm.getSet, value: 'a number, 0 is off'),
  RepeaterCommand('cad', 'Listen before sending', CommandGroup.radio, CommandForm.getSet, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('agc.reset.interval', 'AGC reset', CommandGroup.radio, CommandForm.getSet, value: '0 to 1020 seconds, 0 is off'),
  RepeaterCommand('repeat', 'Repeat packets', CommandGroup.routing, CommandForm.getSet, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('path.hash.mode', 'Path hash size', CommandGroup.routing, CommandForm.getSet, value: '0 is 1 byte, 1 is 2, 2 is 3', values: ['0', '1', '2']),
  RepeaterCommand('loop.detect', 'Loop detection', CommandGroup.routing, CommandForm.getSet, value: 'off, minimal, moderate or strict', values: ['off', 'minimal', 'moderate', 'strict']),
  RepeaterCommand('flood.max', 'Most hops for a flood', CommandGroup.routing, CommandForm.getSet, value: '0 to 64'),
  RepeaterCommand('flood.max.unscoped', 'Most hops without a region', CommandGroup.routing, CommandForm.getSet, value: '0 to 64'),
  RepeaterCommand('flood.max.advert', 'Most hops for an advert', CommandGroup.routing, CommandForm.getSet, value: '0 to 64'),
  RepeaterCommand('txdelay', 'Flood delay factor', CommandGroup.routing, CommandForm.getSet, value: '0 to 2'),
  RepeaterCommand('direct.txdelay', 'Direct delay factor', CommandGroup.routing, CommandForm.getSet, value: '0 to 2'),
  RepeaterCommand('rxdelay', 'Receive delay', CommandGroup.routing, CommandForm.getSet, value: '0 to 20'),
  RepeaterCommand('multi.acks', 'Extra acks', CommandGroup.routing, CommandForm.getSet, value: '0 or 1', values: ['0', '1']),
  RepeaterCommand('advert.interval', 'Zero-hop advert every', CommandGroup.adverts, CommandForm.getSet, value: '60 to 240 minutes, 0 is off', values: ['60', '120', '240', '0']),
  RepeaterCommand('flood.advert.interval', 'Flood advert every', CommandGroup.adverts, CommandForm.getSet, value: '3 to 168 hours, 0 is off', values: ['12', '24', '48', '0']),
  RepeaterCommand('advert.loc', 'Location in adverts', CommandGroup.adverts, CommandForm.getSet, value: 'none, share or prefs', values: ['none', 'share', 'prefs']),
  RepeaterCommand('password', 'Admin password', CommandGroup.access, CommandForm.args, value: 'the new password'),
  RepeaterCommand('guest.password', 'Guest password', CommandGroup.access, CommandForm.getSet, value: 'the new password'),
  RepeaterCommand('ro.password', 'Read-only password', CommandGroup.access, CommandForm.getSet, value: 'the new password'),
  RepeaterCommand('setperm', 'What one contact may do', CommandGroup.access, CommandForm.args, value: 'key, then 0 guest to 3 admin'),
  RepeaterCommand('allow.read.only', 'Reading without a password', CommandGroup.access, CommandForm.getSet, value: 'on or off', values: ['on', 'off'], on: CommandOn.room),
  RepeaterCommand('region', 'All its regions', CommandGroup.regions, CommandForm.plain),
  RepeaterCommand('region get', 'One region', CommandGroup.regions, CommandForm.args, value: 'name, or *'),
  RepeaterCommand('region put', 'Add a region', CommandGroup.regions, CommandForm.args, value: 'name'),
  RepeaterCommand('region remove', 'Remove a region', CommandGroup.regions, CommandForm.args, value: 'name'),
  RepeaterCommand('region allowf', 'Let a region\'s floods through', CommandGroup.regions, CommandForm.args, value: 'name, or *'),
  RepeaterCommand('region denyf', 'Stop a region\'s floods', CommandGroup.regions, CommandForm.args, value: 'name, or *'),
  RepeaterCommand('region home', 'Home region', CommandGroup.regions, CommandForm.bare, value: 'name'),
  RepeaterCommand('region default', 'Default scope', CommandGroup.regions, CommandForm.bare, value: 'name, or <null> for none'),
  RepeaterCommand('region def', 'Add several at once', CommandGroup.regions, CommandForm.args, value: 'names, each inside the one before'),
  RepeaterCommand('region save', 'Keep the region changes', CommandGroup.regions, CommandForm.plain),
  RepeaterCommand('gps', 'GPS state', CommandGroup.gps, CommandForm.bare, value: 'on or off', values: ['on', 'off']),
  RepeaterCommand('gps fix', 'Last GPS fix', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('gps sync', 'Set its clock from GPS', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('gps once', 'Get one fix now', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('gps period', 'Time between fixes', CommandGroup.gps, CommandForm.bare, value: 'like 10m, 0 is always on', values: ['0', '10m', '1h', '1d']),
  RepeaterCommand('gps firstfix', 'Longest wait for a first fix', CommandGroup.gps, CommandForm.bare, value: 'like 5m'),
  RepeaterCommand('gps fix_stats', 'How long fixes took', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('gps diag', 'GPS receiver details', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('gps setloc', 'Use the fix as its location', CommandGroup.gps, CommandForm.plain),
  RepeaterCommand('sensor list', 'Its sensors', CommandGroup.sensors, CommandForm.plain),
  RepeaterCommand('sensor get', 'Read one', CommandGroup.sensors, CommandForm.args, value: 'name'),
  RepeaterCommand('sensor set', 'Change one', CommandGroup.sensors, CommandForm.args, value: 'name and value'),
  RepeaterCommand('bridge.type', 'Bridge type', CommandGroup.bridge, CommandForm.get, on: CommandOn.repeater),
  RepeaterCommand('bridge.enabled', 'Bridge', CommandGroup.bridge, CommandForm.getSet, value: 'on or off', values: ['on', 'off'], on: CommandOn.repeater),
  RepeaterCommand('bridge.delay', 'Bridge delay', CommandGroup.bridge, CommandForm.getSet, value: '0 to 10000 ms', on: CommandOn.repeater),
  RepeaterCommand('bridge.source', 'Which packets it bridges', CommandGroup.bridge, CommandForm.getSet, value: 'logRx or logTx', values: ['logRx', 'logTx'], on: CommandOn.repeater),
  RepeaterCommand('bridge.baud', 'RS-232 speed', CommandGroup.bridge, CommandForm.getSet, value: 'baud', values: ['9600', '19200', '38400', '57600', '115200'], on: CommandOn.repeater),
  RepeaterCommand('bridge.channel', 'ESP-NOW channel', CommandGroup.bridge, CommandForm.getSet, value: '1 to 14', on: CommandOn.repeater),
  RepeaterCommand('bridge.secret', 'ESP-NOW secret', CommandGroup.bridge, CommandForm.getSet, value: 'up to 15 characters', on: CommandOn.repeater),
  // Firmware with MeshSonar's stats push (meshsonar-firmware, repeater-push).
  RepeaterCommand('push', 'Stats push settings', CommandGroup.push, CommandForm.get, on: CommandOn.repeater),
  RepeaterCommand('push on', 'Send its stats over LoRa', CommandGroup.push, CommandForm.plain, on: CommandOn.repeater),
  RepeaterCommand('push off', 'Stop sending its stats', CommandGroup.push, CommandForm.plain, on: CommandOn.repeater),
  RepeaterCommand('push now', 'Send its stats now', CommandGroup.push, CommandForm.plain, on: CommandOn.repeater),
  RepeaterCommand('push.fields', 'What it sends', CommandGroup.push, CommandForm.set, value: 'all, or basic,link,neighbors,radio,regions,sensors,gps,memory,wifi', values: ['basic', 'all'], on: CommandOn.repeater),
  RepeaterCommand('push.interval', 'Stats push every', CommandGroup.push, CommandForm.set, value: '3 to 168 hours', values: ['3', '6', '12', '24'], on: CommandOn.repeater),
  RepeaterCommand('push.neighbors', 'Neighbors and radio every', CommandGroup.push, CommandForm.set, value: '1 to 168 hours', values: ['6', '12', '24', '72'], on: CommandOn.repeater),
  RepeaterCommand('push.alerts', 'Restart, battery and noise alerts', CommandGroup.push, CommandForm.set, value: 'on or off', values: ['on', 'off'], on: CommandOn.repeater),
  RepeaterCommand('push.path', 'How its stats travel', CommandGroup.push, CommandForm.set, value: 'zero, flood, or repeater IDs like a1b2,c3d4', values: ['zero', 'flood'], on: CommandOn.repeater),
];

/// A line to offer. A [complete] one can be sent as it is; the others still need a value.
class CommandOffer {
  final String text, what;
  final bool complete;
  const CommandOffer(this.text, this.what, {required this.complete});
}

/// What people ask a repeater first, offered while the line is empty.
const List<String> firstCommands = ['ver', 'clock', 'neighbors', 'get radio', 'get tx', 'get repeat', 'advert', 'clock sync'];

/// The command of [list] that [typed] stands for: the longest that fits.
RepeaterCommand? commandFor(String typed, {List<RepeaterCommand> list = repeaterCommands}) {
  final t = typed.trimLeft().toLowerCase();
  RepeaterCommand? best;
  var length = 0;
  for (final c in list) {
    for (final l in [c.plainLine, c.valueLine?.trimRight()]) {
      if (l == null || l.length <= length || !(t == l || t.startsWith('$l '))) continue;
      best = c;
      length = l.length;
    }
  }
  return best;
}

/// [typed] as a repeater knows it: the command in small letters, its value as typed ("SET NAME Hill" is "set name Hill"). A phone starts a
/// line with a capital, and a repeater answers "Unknown command" to one.
String tidyCommand(String typed, {List<RepeaterCommand> list = repeaterCommands}) {
  final t = typed.trim(), c = commandFor(t, list: list);
  if (c == null) return t;
  final low = t.toLowerCase();
  for (final l in [c.valueLine?.trimRight(), c.plainLine]) {
    if (l != null && (low == l || low.startsWith('$l '))) return '$l${t.substring(l.length)}';
  }
  return t;
}

/// What to put after what is [typed], in words ("1 to 22 dBm"), while its value is missing or being typed.
String? valueHint(String typed, {List<RepeaterCommand> list = repeaterCommands}) {
  final c = commandFor(typed, list: list), line = c?.valueLine;
  return line != null && typed.trimLeft().toLowerCase().startsWith(line) ? c!.value : null;
}

/// What to offer for [typed]: its values once a command is there, then the commands that start with it, then those with a word of their
/// name or meaning that does ("power" finds `get tx`).
List<CommandOffer> commandOffers(String typed, {required bool room, int max = 40, List<RepeaterCommand> list = repeaterCommands}) {
  final t = typed.trimLeft().toLowerCase();
  if (t.isEmpty) return const [];
  final out = <CommandOffer>[];
  void add(String text, String what, {required bool complete}) {
    if (out.length >= max || text == t || out.any((o) => o.text == text)) return;
    out.add(CommandOffer(text, what, complete: complete));
  }

  final now = commandFor(t, list: list), line = now?.valueLine;
  if (line != null && t.startsWith(line)) {
    for (final v in now!.values) {
      if ('$line$v'.toLowerCase().startsWith(t)) add('$line$v', now.what, complete: true);
    }
  }
  final here = [for (final c in list) if (c.isFor(room: room)) c];
  void offer(RepeaterCommand c, bool Function(String line) fits) {
    final p = c.plainLine, v = c.valueLine;
    if (p != null && fits(p)) add(p, c.what, complete: true);
    if (v != null && fits(v)) add(v, c.value == null ? c.what : '${c.what}: ${c.value}', complete: false);
  }

  for (final c in here) {
    offer(c, (l) => l.startsWith(t));
  }
  bool word(String s) => s.toLowerCase().split(RegExp(r'[ .]')).any((w) => w.startsWith(t));
  for (final c in here) {
    if (word(c.name) || word(c.what)) offer(c, (_) => true);
  }
  return out;
}

/// Why [line] cannot be sent at all, or null. Everything else goes out as typed, as in the official app.
String? commandProblem(String line) {
  final c = line.trim();
  if (c.isEmpty) return 'Type a command first.';
  if (c.length > maxCliCommandChars) return 'Too long. A command has at most $maxCliCommandChars characters.';
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(c)) return 'A command is one line of plain text.';
  // The app numbers each command this way to know its answer.
  if (c.length > 2 && c[2] == '|') return 'Leave out the first two characters and the line after them.';
  // Answered only on the repeater's own USB port (CommonCLI.cpp, sender_timestamp == 0).
  if (c.startsWith('erase') || c.startsWith('stats-') || c == 'log' || c == 'get acl' || RegExp(r'^[gs]et prv\.key').hasMatch(c) || c.startsWith('set freq')) {
    return 'This one only works over the repeater\'s USB cable.';
  }
  // It takes every line after it as a region's name until an empty one comes.
  if (c.startsWith('region load')) return 'Use "region put" or "region def" instead: "region load" takes every later command as a region name.';
  final need = commandFor(c);
  if (need != null && need.value != null && c == need.valueLine?.trimRight() && need.form != CommandForm.bare && need.name != 'ro.password') {
    return 'It needs a value: ${need.value}.';
  }
  return null;
}

const List<(String, String)> _warnings = [
  // A repeater matches the start of a line only, so "rebootnow" reboots too.
  ('reboot', 'It restarts and is off the air for a few seconds.'),
  ('clkreboot', 'Its clock is reset and it restarts.'),
  ('poweroff', 'It turns off. Someone has to go there to turn it on again.'),
  ('shutdown', 'It turns off. Someone has to go there to turn it on again.'),
  ('start ota', 'It opens its own Wi-Fi for an update. Someone has to be near it.'),
  ('set radio ', 'Wrong values cut it off from the mesh. Check them first.'),
  ('tempradio ', 'Wrong values cut it off from the mesh until the time is over.'),
  ('set repeat off', 'It stops passing on packets for others.'),
  ('password ', 'You need the new password for the next login.'),
  ('clear stats', 'Its counters go back to zero.'),
  ('log erase', 'Its packet log is erased.'),
];

/// What to say before [line] is sent, or null when it needs no question.
String? commandWarning(String line) {
  final c = line.trim().toLowerCase();
  for (final (start, why) in _warnings) {
    if (c.startsWith(start)) return why;
  }
  return null;
}

/// Reads only, so it may be sent again when no answer comes.
bool isReadCommand(String line) {
  final c = line.trim();
  return c.startsWith('get ') ||
      c.startsWith('region get ') ||
      c.startsWith('region list') ||
      c.startsWith('sensor get ') ||
      const {
        'ver', 'board', 'clock', 'neighbors', 'powersaving', 'power', 'memory', 'eth.status', 'region', 'region home', 'region default', 'sensor list', //
        'gps', 'gps fix', 'gps period', 'gps firstfix', 'gps fix_stats', 'gps diag',
      }.contains(c);
}

/// The repeater does this without an answer.
bool isSilentCommand(String line) => RegExp('^(reboot|clkreboot|poweroff|shutdown)').hasMatch(line.trim());
