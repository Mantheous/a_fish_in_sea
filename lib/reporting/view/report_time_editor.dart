import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../model/reported_entry.dart';

// Hoisted: the editor rebuilds on every nudge; DateFormat construction
// parses ICU skeletons.
final _timeFormat = DateFormat('h:mm a');

/// Where a nudge is applied.
enum ReportNudgeTarget {
  /// Moves both edges: "I actually started 15 minutes later".
  shift,

  /// Moves the end edge only: "It ran 15 minutes longer".
  end,
}

/// In-place time correction for a reported interval.
///
/// Modelled on the two apps this app's author actually uses for time
/// entry: Google Calendar's event inspector (start/end fields you can tap
/// and type/dial in, with the calendar still visible behind it) and
/// Toggl's entry row (one-tap duration nudges instead of dragging a dial).
/// Correction used to require a modal circular dial, which hid the
/// calendar and made a five-minute fix a precision drag. Everything here
/// is a tap, the numbers are explicit, and the parent writes each change
/// immediately (so Undo reverts it like any other edit).
class ReportTimeEditor extends StatelessWidget {
  const ReportTimeEditor({
    super.key,
    required this.start,
    required this.end,
    required this.onChanged,
    this.enabled = true,
    this.dense = false,
  });

  /// Current interval. The parent re-renders from the store after each
  /// change, so this widget stays stateless and always shows stored truth.
  final DateTime start;
  final DateTime end;

  /// Called with the full new interval. Both edges are always supplied so
  /// the caller can write one atomic record.
  final void Function(DateTime start, DateTime end) onChanged;

  /// False for live recordings, which are read-only while running.
  final bool enabled;

  /// Tighter layout for the calendar side panel (no section captions).
  final bool dense;

  int get _lengthMinutes {
    final minutes = end.difference(start).inMinutes;
    return minutes < 1 ? 1 : minutes;
  }

  /// Wall-clock minute arithmetic. The timeline is a clock: a 45-minute
  /// report must stay 45 minutes across a daylight-saving change, so this
  /// reconstructs through the calendar constructor instead of adding a
  /// fixed duration.
  static DateTime _shift(DateTime time, int minutes) => DateTime(
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
    time.second,
    time.millisecond,
    time.microsecond + minutes * 60000000,
  );

  void _apply(ReportNudgeTarget target, int deltaMinutes) {
    if (!enabled || deltaMinutes == 0) return;
    final duration = _lengthMinutes;
    // Nudges are exact: "+5m" means five minutes. The calendar's snap grid
    // belongs to dragging, not to an explicit number the user asked for.
    if (target == ReportNudgeTarget.shift) {
      final newStart = _shift(start, deltaMinutes);
      onChanged(newStart, _shift(newStart, duration));
      return;
    }
    final newEnd = _shift(end, deltaMinutes);
    if (!newEnd.isAfter(start)) return;
    onChanged(start, newEnd);
  }

  Future<void> _pick(BuildContext context, {required bool isStart}) async {
    if (!enabled) return;
    final current = isStart ? start : end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: isStart ? 'Report started' : 'Report ended',
    );
    if (picked == null) return;
    final pickedAt = DateTime(
      current.year,
      current.month,
      current.day,
      picked.hour,
      picked.minute,
    );
    if (isStart) {
      final duration = _lengthMinutes;
      onChanged(pickedAt, _shift(pickedAt, duration));
    } else {
      if (!pickedAt.isAfter(start)) return;
      onChanged(start, pickedAt);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gap = dense ? 6.0 : 8.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _TimeField(
                key: const ValueKey('report-time-start'),
                label: 'Started',
                value: start,
                enabled: enabled,
                onTap: () => _pick(context, isStart: true),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gap),
              child: Icon(
                Icons.arrow_forward,
                size: 14,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Expanded(
              child: _TimeField(
                key: const ValueKey('report-time-end'),
                label: 'Ended',
                value: end,
                enabled: enabled,
                onTap: () => _pick(context, isStart: false),
              ),
            ),
          ],
        ),
        SizedBox(height: gap),
        _nudgeRow(
          context,
          label: 'Shift',
          target: ReportNudgeTarget.shift,
          tooltip: 'Move the whole report earlier or later',
        ),
        SizedBox(height: dense ? 4 : 6),
        _nudgeRow(
          context,
          label: 'Length',
          target: ReportNudgeTarget.end,
          tooltip: 'End the report earlier or later',
        ),
      ],
    );
  }

  Widget _nudgeRow(
    BuildContext context, {
    required String label,
    required ReportNudgeTarget target,
    required String tooltip,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        SizedBox(
          width: 46,
          child: Tooltip(
            message: tooltip,
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        // Wrap instead of a fixed Row: the side panel can be dragged narrow,
        // and an overflowing nudge row made the whole card paint an error
        // stripe instead of staying usable.
        Expanded(
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final delta in const [-15, -5, 5, 15])
                _NudgeChip(
                  key: ValueKey(
                    'report-${target == ReportNudgeTarget.shift ? 'shift' : 'length'}:'
                    '${delta > 0 ? '+' : ''}$delta',
                  ),
                  label: '${delta > 0 ? '+' : '−'}${delta.abs()}m',
                  enabled: enabled,
                  onTap: () => _apply(target, delta),
                ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Text(_durationLabel(_lengthMinutes), style: theme.textTheme.labelMedium),
      ],
    );
  }
}

String _durationLabel(int minutes) {
  if (minutes < 60) return '${minutes}m';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? '${hours}h' : '${hours}h ${rest}m';
}

/// Tappable start/end field. Reads like an inspector row: a quiet caption
/// over a value you can hit anywhere.
class _TimeField extends StatelessWidget {
  const _TimeField({
    super.key,
    required this.label,
    required this.value,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final DateTime value;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              _timeFormat.format(value),
              style: theme.textTheme.titleSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small square nudge button. Sized for a dense panel; the tap target is
/// padded to 32px so it stays usable on touch.
class _NudgeChip extends StatelessWidget {
  const _NudgeChip({
    super.key,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            constraints: const BoxConstraints(minWidth: 34, minHeight: 28),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              color: enabled
                  ? theme.colorScheme.surfaceContainerHighest
                  : theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.4,
                    ),
            ),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
                color: enabled
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Attendance chips for a manual report. Kept next to the time editor so a
/// correction ("I was only there for part of it") is one surface, not a
/// second dialog.
class ReportStatusSelector extends StatelessWidget {
  const ReportStatusSelector({
    super.key,
    required this.status,
    required this.onChanged,
  });

  final ReportStatus status;
  final ValueChanged<ReportStatus> onChanged;

  static String labelFor(ReportStatus status) => switch (status) {
    ReportStatus.attended => 'Attended',
    ReportStatus.partial => 'Partial',
    ReportStatus.missed => 'Missed',
    ReportStatus.extra => 'Extra',
  };

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final value in ReportStatus.values)
          ChoiceChip(
            key: ValueKey('report-status:${value.name}'),
            label: Text(labelFor(value)),
            selected: value == status,
            visualDensity: VisualDensity.compact,
            labelStyle: Theme.of(context).textTheme.labelSmall,
            onSelected: (_) => onChanged(value),
          ),
      ],
    );
  }
}
