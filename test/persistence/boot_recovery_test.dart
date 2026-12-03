import 'dart:convert';

import 'package:a_fish_in_sea/common/persistence/boot_recovery.dart';
import 'package:a_fish_in_sea/common/persistence/legacy_minified_keys.dart';
import 'package:a_fish_in_sea/common/persistence/tolerant_hydrated_storage.dart';
import 'package:a_fish_in_sea/common/usage/usage_log.dart';
import 'package:a_fish_in_sea/demo/demo_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

/// The web failure shape: one object read rejects while its siblings work.
class UnknownReadError implements Exception {
  const UnknownReadError(this.text);

  final String text;
}

class _FakeBox {
  _FakeBox(this.values, this.failing);

  final Map<Object, Object?> values;
  final Set<Object> failing;
  final Map<Object, Object?> written = {};
  final List<Object> deleted = <Object>[];
  int clears = 0;

  Future<Object?> read(Object key) async {
    if (failing.contains(key)) {
      throw UnknownReadError('Failed to read value containing: ${values[key]}');
    }
    return values[key];
  }

  Future<void> write(Object key, Object? value) async {
    written[key] = value;
    values[key] = value;
  }

  Future<void> remove(Object key) async {
    deleted.add(key);
    values.remove(key);
  }
}

class _CountCubit extends HydratedCubit<int> {
  _CountCubit(this.prefix) : super(0);

  final String prefix;

  @override
  String get storagePrefix => prefix;

  @override
  int fromJson(Map<String, dynamic> json) => json['count'] as int? ?? 0;

  @override
  Map<String, dynamic> toJson(int state) => {'count': state};

  void increment() => emit(state + 1);
}

void main() {
  late _FakeBox box;
  late Storage previousStorage;
  late MemoryUsageStore usageStore;

  setUp(() async {
    try {
      previousStorage = HydratedBloc.storage;
    } catch (_) {
      previousStorage = TolerantHydratedStorage(
        TolerantHydratedSnapshot(readable: {}, skippedKeys: [], errorTypes: {}),
        writer: (_, __) async {},
        deleter: (_) async {},
      );
    }
    box = _FakeBox(
      {
        'GoodCubit': {'count': 7},
        'SyncMetaCubit': {'cursor': 'do-not-touch'},
      },
      const {'SyncMetaCubit'},
    );
    BootRecovery.instance.resetForTest();
    DemoMode.isActive = false;
    await UsageLog.instance.resetForTest();
    usageStore = MemoryUsageStore();
    await UsageLog.instance.openWithStore(usageStore);
  });

  tearDown(() async {
    HydratedBloc.storage = previousStorage;
    BootRecovery.instance.resetForTest();
    DemoMode.isActive = false;
    await UsageLog.instance.resetForTest();
  });

  test('one unreadable key is skipped, every sibling loads', () async {
    final snapshot = await readHydratedEntriesPerKey(
      keys: box.values.keys,
      read: box.read,
      onSkipped: BootRecovery.instance.record,
    );

    expect(snapshot.readable.keys, ['GoodCubit']);
    expect(snapshot.skippedKeys, ['SyncMetaCubit']);
    expect(snapshot.errorTypes, {'UnknownReadError': 1});
    expect(BootRecovery.instance.syncMetaUnreadable, isTrue);

    final storage = TolerantHydratedStorage(
      snapshot,
      writer: box.write,
      deleter: box.remove,
    );
    HydratedBloc.storage = storage;
    // Boot proceeds: the readable cubit restores, the skipped cubit falls
    // back to its initial state, and neither is cleared on disk.
    expect(_CountCubit('GoodCubit').state, 7);
    final skipped = _CountCubit('SyncMetaCubit');
    expect(skipped.state, 0);
    skipped.increment();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(box.written.containsKey('SyncMetaCubit'), isFalse);
    expect(box.values['SyncMetaCubit'], {'cursor': 'do-not-touch'});
    expect(box.written['GoodCubit'], {'count': 7});
    expect(box.clears, 0);

    await storage.delete('SyncMetaCubit');
    await storage.delete('GoodCubit');
    expect(
      box.deleted,
      ['GoodCubit'],
      reason: 'deleting a skipped key must not touch the original record',
    );
  });

  test('legacy migration never overwrites a skipped stable key', () async {
    final snapshot = await readHydratedEntriesPerKey(
      keys: box.values.keys,
      read: box.read,
      onSkipped: BootRecovery.instance.record,
    );
    snapshot.readable['minified:old'] = {'filters': []};
    snapshot.skippedKeys.add('TasksViewOptionsCubit');

    final migrated = await migrateLegacyHydratedKeysFrom(
      SnapshotHydratedBox(snapshot, box.write),
    );

    expect(migrated, isEmpty);
    expect(box.written.containsKey('TasksViewOptionsCubit'), isFalse);
    expect(box.values['SyncMetaCubit'], {'cursor': 'do-not-touch'});
  });

  test('recovery log carries count and error type only', () async {
    BootRecovery.instance.record(
      'SyncMetaCubit',
      const UnknownReadError('note: private user text'),
    );
    BootRecovery.instance.reportToUsageLog();
    await UsageLog.instance.settleForTest();

    final batch = await UsageLog.instance.takeBatch();
    expect(batch.events, hasLength(2));
    final action = batch.events.first;
    expect(action['name'], 'boot.recovery');
    expect(action['meta'], {'skipped': 1, 'syncmeta': true});
    final error = batch.events.last;
    expect(error['kind'], 'error');
    expect((error['meta'] as Map)['type'], 'unknownreaderror');
    expect(jsonEncode(batch.events), isNot(contains('private user text')));
  });

  testWidgets('one notice is shown on the app frame and can be dismissed', (
    tester,
  ) async {
    BootRecovery.instance.record(
      'SyncMetaCubit',
      const UnknownReadError('private text'),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: BootRecoveryNotice(child: Scaffold(body: Text('app'))),
      ),
    );

    expect(find.byKey(bootRecoveryBannerKey), findsOneWidget);
    expect(
      find.textContaining('Skipped 1 unreadable saved item'),
      findsOneWidget,
    );
    expect(find.textContaining('Nothing was deleted'), findsOneWidget);
    expect(find.textContaining('Automatic sync was paused'), findsOneWidget);
    expect(find.byKey(bootRecoveryDismissKey), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(bootRecoveryDismissKey));
    await tester.pumpAndSettle();
    expect(find.byKey(bootRecoveryBannerKey), findsNothing);
  });
}
