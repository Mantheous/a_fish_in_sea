import 'package:a_fish_in_sea/common/persistence/tolerant_hydrated_storage.dart';
import 'package:a_fish_in_sea/nodes/model/node.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

import 'support/sync_test_device.dart';

void main() {
  setUp(() {
    HydratedBloc.storage = TolerantHydratedStorage(
      TolerantHydratedSnapshot(readable: {}, skippedKeys: [], errorTypes: {}),
      writer: (_, __) async {},
      deleter: (_) async {},
    );
  });
  test('unreadable sync meta gates boot and first automatic pull', () async {
    final server = FakeSyncClient();
    final device = SyncTestDevice(server, mobileTrackingAvailable: false);
    await device.signIn();

    // The same item exists locally with an unsynced edit and remotely with
    // newer content. With no per-item hashes, a pull would treat the local
    // edit as stale and overwrite it.
    device.nodes.addNode(
      Node(id: 't1', title: 'local edit', createdAt: DateTime(2026)),
    );
    server.store.putIfAbsent('nodes', () => {})['t1'] = SyncRow(
      device.nodes.state.first.toJson()..['title'] = 'cloud edit',
      false,
      server.clock,
    );

    // main.dart skips boot's pull and arms this one-shot gate when
    // BootRecovery.syncMetaUnreadable is true.
    await device.engine.boot(allowInitialPull: false);
    expect(server.pullCursors, isEmpty);
    expect(device.nodes.state.single.title, 'local edit');

    device.engine.holdNextAutoPull();
    device.engine.startAutoSync(interval: const Duration(milliseconds: 100));
    try {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        server.pullCursors,
        isEmpty,
        reason: 'first automatic pull must not clobber unsynced edits',
      );
      expect(device.nodes.state.single.title, 'local edit');

      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        server.pullCursors,
        hasLength(1),
        reason: 'later automatic sync still works',
      );
    } finally {
      device.engine.stopAutoSync();
      device.engine.stopAutoSyncOnChanges();
    }

    // An explicit user action is not swallowed by the recovery gate.
    await device.engine.syncNow();
    expect(server.pullCursors, hasLength(2));
  });
}
