import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/channel_admin.dart';
import 'package:meshsonar/chat/channel_secret.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/secret_store.dart';
import 'package:meshsonar/chat/store.dart';

const radio = 'aa00000000000000000000000000000000000000000000000000000000000001';

/// The phone's own key store answers late. In memory it answers at once, which hid the fault.
class SlowSecrets extends InMemorySecretStore {
  int failWrites = 0;
  @override
  Future<void> write(String ref, Uint8List secret) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (failWrites > 0) {
      failWrites--;
      throw StateError('key store');
    }
    await super.write(ref, secret);
  }
}

class SlotRadio implements ChannelRadio {
  final List<RadioSlot> list;
  int running = 0, most = 0;
  SlotRadio(this.list);
  @override
  int? get maxChannels => list.length;
  @override
  Future<List<RadioSlot>> slots() async {
    running++;
    if (running > most) most = running;
    await Future<void>.delayed(const Duration(milliseconds: 2));
    running--;
    return List.of(list);
  }

  @override
  Future<void> write(int slot, String name, Uint8List secret16) async => list[slot] = RadioSlot(slot, name, secret16);
  @override
  Future<void> clear(int slot) async => list[slot] = RadioSlot(slot, '', Uint8List(16));
}

void main() {
  final key = Uint8List.fromList(List.generate(16, (i) => 0x51 + i));
  late SlowSecrets secrets;
  late ChatStore store;
  setUp(() {
    secrets = SlowSecrets();
    store = ChatStore.inMemory(secrets: secrets);
  });
  tearDown(() => store.close());

  ChannelAdmin adminFor(SlotRadio r) => ChannelAdmin(store: store, radio: () => r, wardriveChannelName: () => '#wardriving', onChanged: () {});
  SlotRadio threeChannels() => SlotRadio([
        RadioSlot(0, '#one', hashtagSecret16('#one')),
        RadioSlot(1, 'Saturday crew', key),
        RadioSlot(2, '#two', hashtagSecret16('#two')),
      ]);

  test('the same channel saved twice at once is one row with one readable secret', () async {
    Future<Channel> save(String name) => store.channels.save(Channel(radioId: radio, slot: 1, name: name, kind: ChannelKind.private), secret: key);
    final both = await Future.wait([save('Saturday crew'), save('Saturday crew')]);
    expect(both.first.id, both.last.id);
    final row = store.channels.list(radio).single;
    expect(await store.channels.secretOf(row), key);
    expect(secrets.length, 1, reason: 'no secret is left behind without a channel');
  });

  test('two channel reads at once: one after the other, every channel is there', () async {
    final r = threeChannels();
    final admin = adminFor(r);
    expect(await Future.wait([admin.syncFromRadio(radio), admin.syncFromRadio(radio)]), [true, true]);
    expect(r.most, 1);
    expect(store.channels.list(radio).map((c) => c.name), ['#one', 'Saturday crew', '#two']);
  });

  test('a channel stored by another part of the app during the read does not end the read', () async {
    final admin = adminFor(threeChannels());
    final read = admin.syncFromRadio(radio);
    await store.channels.save(Channel(radioId: radio, slot: 1, name: 'Saturday crew', kind: ChannelKind.private), secret: key);
    expect(await read, isTrue);
    expect(store.channels.list(radio).map((c) => c.slot), [0, 1, 2]);
  });

  test('a store that fails answers false instead of throwing, and the next read completes', () async {
    final admin = adminFor(threeChannels());
    secrets.failWrites = 1;
    expect(await admin.syncFromRadio(radio), isFalse);
    expect(await admin.syncFromRadio(radio), isTrue);
    expect(store.channels.list(radio), hasLength(3));
  });
}
