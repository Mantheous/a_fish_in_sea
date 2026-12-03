import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';

import 'legacy_minified_keys.dart';

/// A per-key read from persisted storage. Web uses `LazyBox.get(key)` (one
/// IndexedDB object read) instead of Hive's `openBox` which issues a single
/// `getAll()` for the entire box.
typedef BootValueReader = Future<Object?> Function(Object key);

/// Persists one key. Never used for keys whose read failed.
typedef BootValueWriter = Future<void> Function(Object key, Object? value);

/// Removes one key. Kept separate from [BootValueWriter] because Hive treats
/// `put(key, null)` as a null value, not a deletion.
typedef BootValueDeleter = Future<void> Function(Object key);

/// Pure result of one boot-time scan. Only readable values are carried
/// forward; failed keys stay in the original store, untouched.
@visibleForTesting
class TolerantHydratedSnapshot {
  TolerantHydratedSnapshot({
    required Map<Object, Object?> readable,
    required List<Object> skippedKeys,
    required Map<String, int> errorTypes,
  }) : readable = Map<Object, Object?>.of(readable),
       skippedKeys = List<Object>.of(skippedKeys),
       errorTypes = Map<String, int>.of(errorTypes);

  final Map<Object, Object?> readable;
  final List<Object> skippedKeys;
  final Map<String, int> errorTypes;
}

/// Reads every key on its own so one unreadable value cannot reject the
/// whole box. [onSkipped] receives the key and the exception; callers must
/// log the type only.
Future<TolerantHydratedSnapshot> readHydratedEntriesPerKey({
  required Iterable<Object> keys,
  required BootValueReader read,
  void Function(Object key, Object error)? onSkipped,
}) async {
  final readable = <Object, Object?>{};
  final skipped = <Object>[];
  final types = <String, int>{};
  for (final key in keys) {
    try {
      readable[key] = await read(key);
    } catch (error) {
      skipped.add(key);
      final type = error.runtimeType.toString();
      types[type] = (types[type] ?? 0) + 1;
      onSkipped?.call(key, error);
    }
  }
  return TolerantHydratedSnapshot(
    readable: readable,
    skippedKeys: skipped,
    errorTypes: types,
  );
}

/// [Storage] for hydrated_bloc backed by the readable boot snapshot.
///
/// Writes go through to the same box for keys that were read successfully.
/// A skipped key is held in memory for this launch only: hydrating its cubit
/// would otherwise immediately persist an empty default over the unreadable
/// original (sync cursors and per-item hashes live there).
class TolerantHydratedStorage implements Storage {
  TolerantHydratedStorage(
    this.snapshot, {
    required this.writer,
    required this.deleter,
  });

  final TolerantHydratedSnapshot snapshot;
  final BootValueWriter writer;
  final BootValueDeleter deleter;

  bool _protected(Object key) => snapshot.skippedKeys.contains(key);

  @override
  dynamic read(String key) => snapshot.readable[key];

  @override
  Future<void> write(String key, dynamic value) async {
    snapshot.readable[key] = value;
    if (_protected(key)) return;
    await writer(key, value);
  }

  @override
  Future<void> delete(String key) async {
    snapshot.readable.remove(key);
    if (_protected(key)) return;
    await deleter(key);
  }

  /// A recovery boot never bulk-clears device data: hydrated_bloc's reset
  /// paths must not turn one damaged row into an empty device.
  @override
  Future<void> clear() async {}

  @override
  Future<void> close() async {}
}

/// Read/write view used by the legacy key migration. Skipped keys count as
/// present and reject writes, so a legacy payload cannot overwrite them.
class SnapshotHydratedBox implements LegacyHydratedBox {
  SnapshotHydratedBox(this.snapshot, this.writer);

  final TolerantHydratedSnapshot snapshot;
  final BootValueWriter writer;

  @override
  Iterable<Object> get keys => snapshot.readable.keys;

  @override
  Object? get(Object key) => snapshot.readable[key];

  @override
  bool containsKey(Object key) =>
      snapshot.readable.containsKey(key) || snapshot.skippedKeys.contains(key);

  @override
  Future<void> put(Object key, Object? value) async {
    if (snapshot.skippedKeys.contains(key)) return;
    snapshot.readable[key] = value;
    await writer(key, value);
  }
}
