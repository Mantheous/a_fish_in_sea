import 'package:flutter/material.dart';

import '../usage/usage_log.dart';
import 'stable_storage_keys.dart';

/// What this launch skipped while opening the persisted hydrated box.
///
/// Only stable storage keys and exception **types** are kept here. Neither
/// exception messages/stacks nor any user content ever enter this holder or
/// the usage log.
class BootRecovery {
  BootRecovery._();

  static final BootRecovery instance = BootRecovery._();

  final List<String> skippedKeys = <String>[];
  final Map<String, int> errorTypes = <String, int>{};

  bool _noticeConsumed = false;

  bool get isEmpty => skippedKeys.isEmpty;

  /// True when sync bookkeeping (cursors, per-item hashes, account
  /// snapshots) could not be read. An automatic pull in this state could
  /// treat unsynced local edits as deletions, so boot gates it.
  bool get syncMetaUnreadable =>
      skippedKeys.contains(StableStorageKeys.syncMeta);

  /// Records one failed per-key read. [error] is used for its type only.
  void record(Object key, Object error) {
    final name = key.toString();
    if (!skippedKeys.contains(name)) skippedKeys.add(name);
    final type = error.runtimeType.toString();
    errorTypes[type] = (errorTypes[type] ?? 0) + 1;
    _noticeConsumed = false;
  }

  /// One-shot notice payload for the app shell. A second app build cannot
  /// show the same recovery notice again.
  BootRecoveryNoticeData? consumeNotice() {
    if (isEmpty || _noticeConsumed) return null;
    _noticeConsumed = true;
    return BootRecoveryNoticeData(
      skipped: skippedKeys.length,
      syncMetaUnreadable: syncMetaUnreadable,
    );
  }

  /// Called from `main()` after the usage log is open: logging before that
  /// would silently drop the event.
  void reportToUsageLog() {
    if (isEmpty) return;
    UsageLog.instance.action(
      'boot.recovery',
      meta: {'skipped': skippedKeys.length, 'syncMeta': syncMetaUnreadable},
    );
    for (final entry in errorTypes.entries) {
      UsageLog.instance.errorType(
        'boot.recovery',
        entry.key,
        count: entry.value,
      );
    }
  }

  @visibleForTesting
  void resetForTest() {
    skippedKeys.clear();
    errorTypes.clear();
    _noticeConsumed = false;
  }
}

class BootRecoveryNoticeData {
  const BootRecoveryNoticeData({
    required this.skipped,
    required this.syncMetaUnreadable,
  });

  final int skipped;
  final bool syncMetaUnreadable;

  String get message {
    final base =
        'Skipped $skipped unreadable saved item'
        '${skipped == 1 ? '' : 's'} while opening your data. '
        'Nothing was deleted; all readable saved items were kept.';
    return syncMetaUnreadable
        ? '$base Automatic sync was paused once so unsynced local edits '
              'cannot be overwritten.'
        : base;
  }
}

/// Wraps the app shell in a one-time recovery notice on the next frame.
/// Deliberately a stack overlay rather than a page: boot must not navigate
/// away from whatever screen restored state (or sign-in) requires.
class BootRecoveryNotice extends StatefulWidget {
  const BootRecoveryNotice({super.key, required this.child});

  final Widget child;

  @override
  State<BootRecoveryNotice> createState() => _BootRecoveryNoticeState();
}

class _BootRecoveryNoticeState extends State<BootRecoveryNotice> {
  final BootRecoveryNoticeData? _notice = BootRecovery.instance.consumeNotice();
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final notice = _notice;
    final show = notice != null && !_dismissed;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(excluding: show, child: widget.child),
        if (show)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: MaterialBanner(
                key: bootRecoveryBannerKey,
                content: Text(notice.message),
                leading: const Icon(Icons.restore_page_outlined),
                actions: [
                  TextButton(
                    key: bootRecoveryDismissKey,
                    onPressed: () => setState(() => _dismissed = true),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

const bootRecoveryBannerKey = Key('boot-recovery-banner');
const bootRecoveryDismissKey = Key('boot-recovery-dismiss');
