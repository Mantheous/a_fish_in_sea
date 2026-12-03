import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../common/time/local_date.dart';
import '../service/calendar_report.dart';
import 'report_chip.dart';

// Hoisted: DateFormat construction parses ICU skeletons; the lane can hold
// a dozen chips and this runs on every calendar rebuild.
final _chipTimeFormat = DateFormat('h:mm a');

/// Time label a chip shows, matching the wording the old report tiles used.
String reportChipTimeLabel(ReportBlock block) {
  final range =
      '${_chipTimeFormat.format(block.start)} – ${_chipTimeFormat.format(block.end)}';
  return switch (block.kind) {
    ReportBlockKind.live =>
      'Recording since ${_chipTimeFormat.format(block.start)}',
    ReportBlockKind.timer => '$range · timer',
    ReportBlockKind.accepted => '$range · accepted',
  };
}

/// Called when a drag settles on a new interval for a reported block.
typedef ReportIntervalChanged =
    void Function(ReportBlock block, DateTime start, DateTime end);

/// The report column of one day in the Plan + Report view.
///
/// This is a plain overlay on the single plan calendar, positioned in the
/// trailing half of the day cell by `ReportLaneOverlay`. It is *not* a
/// calendar: it owns no scrollable, no controller and no navigation. The
/// overlay hands it the plan grid's [scrollOffset] and [pixelsPerMinute],
/// so chips move exactly with the plan tiles underneath. Only the chips
/// take pointers — empty lane area lets taps, scrolls and day-changing
/// swipes fall through to the plan calendar.
///
/// A selected (tapped) chip shows the same white resize circles as calendar
/// events; dragging them adjusts the reported interval directly. The drag
/// preview stays local so a chip follows the pointer without re-laying out
/// the plan calendar every frame.
class ReportLaneView extends StatefulWidget {
  const ReportLaneView({
    super.key,
    required this.blocks,
    required this.day,
    required this.startHour,
    required this.endHour,
    required this.colorFor,
    required this.onTap,
    this.selectedId,
    this.snapMinutes = 5,
    this.onIntervalChanged,
    this.onRecord,
    this.onDeleted,
    this.isRtl = false,
    this.pixelsPerMinute,
    this.onPointerSignal,
  });

  /// The day's report blocks, already ordered by start time.
  final List<ReportBlock> blocks;

  /// Midnight of the day the lane belongs to.
  final DateTime day;

  /// First and last hour the day/week grid renders, e.g. 6 and 24.
  final double startHour;
  final double endHour;

  final Color Function(ReportBlock block) colorFor;
  final ValueChanged<ReportBlock> onTap;

  /// Display id of the report chip the user selected, if any.
  final String? selectedId;

  /// Grid the resize handles snap to.
  final int snapMinutes;

  /// Commits a dragged interval. Live recordings never call this.
  final ReportIntervalChanged? onIntervalChanged;

  /// Starts another recording for the report's task. Null hides the chip's
  /// play button; live chips never show it.
  final ValueChanged<ReportBlock>? onRecord;

  /// Deletes a selected recording. Live recordings never call this.
  final ValueChanged<ReportBlock>? onDeleted;

  final bool isRtl;

  /// Vertical scale of the plan grid. Null lets the lane derive it from
  /// its height (standalone use, where the lane *is* a whole day tall).
  final double? pixelsPerMinute;

  /// Optional signal handler for forwarding wheel scrolls to the plan grid.
  final ValueChanged<PointerSignalEvent>? onPointerSignal;

  @override
  State<ReportLaneView> createState() => _ReportLaneViewState();
}

class _ReportLaneViewState extends State<ReportLaneView> {
  /// The dragged edge clamped to the visible grid. Delta math starts here so
  /// a chip whose real edge is past midnight (drawn at the grid bottom) still
  /// follows the pointer as soon as it moves inward.
  ReportBlock? _dragBase;
  ReportBlock? _dragPreview;
  bool _dragTop = true;
  double _dragDy = 0;
  double _dragPxPerMinute = 1;
  Offset? _dragInitialPosition;

  /// True while the chip body (not an edge circle) is being dragged, which
  /// moves the whole reported interval instead of resizing one edge.
  bool _dragIsMove = false;

  bool get _dragging => _dragBase != null && _dragPreview != null;

  /// Display id of the chip whose body is under the pointer drag.
  String? get _movingId => _dragIsMove ? _dragBase?.displayId : null;

  DateTime get _gridStart => DateTime(
    widget.day.year,
    widget.day.month,
    widget.day.day,
    0,
    (widget.startHour * 60).round(),
  );

  DateTime get _gridEnd => DateTime(
    widget.day.year,
    widget.day.month,
    widget.day.day,
    0,
    (widget.endHour * 60).round(),
  );

  List<ReportBlock> get _displayBlocks {
    final preview = _dragPreview;
    if (preview == null) return widget.blocks;
    return [
      for (final block in widget.blocks)
        if (block.displayId == preview.displayId) preview else block,
    ];
  }

  void _beginHandleDrag(ReportBlock block, bool top, double pxPerMinute) {
    if (block.kind == ReportBlockKind.live) return;
    // Only the dragged edge is re-anchored; the other edge keeps its stored
    // time so fixing a clipped end never truncates a clipped start.
    final base = top
        ? (block.start.isBefore(_gridStart)
              ? resizedReportBlock(
                  block,
                  newStart: _gridStart,
                  snapMinutes: widget.snapMinutes,
                )
              : block)
        : (block.end.isAfter(_gridEnd)
              ? resizedReportBlock(
                  block,
                  newEnd: _gridEnd,
                  snapMinutes: widget.snapMinutes,
                )
              : block);
    setState(() {
      _dragBase = base;
      _dragPreview = base;
      _dragTop = top;
      _dragIsMove = false;
      _dragDy = 0;
      _dragPxPerMinute = pxPerMinute <= 0 ? 1 : pxPerMinute;
    });
  }

  /// Body drag: move the whole reported interval, keeping its length, the
  /// same way dragging a plan tile moves the plan.
  void _beginMoveDrag(ReportBlock block, double pxPerMinute, Offset position) {
    if (block.kind == ReportBlockKind.live) return;
    setState(() {
      _dragBase = block;
      _dragPreview = block;
      _dragIsMove = true;
      _dragInitialPosition = position;
      _dragDy = 0;
      _dragPxPerMinute = pxPerMinute <= 0 ? 1 : pxPerMinute;
    });
  }

  /// Wall-clock minute arithmetic: the ruler is a clock, so a 45-minute
  /// report stays 45 minutes across a daylight-saving change.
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

  void _updateMoveDrag(Offset globalPosition) {
    final base = _dragBase;
    final initial = _dragInitialPosition;
    if (base == null || initial == null) return;
    _dragDy = globalPosition.dy - initial.dy;
    final minutes = _dragDy / _dragPxPerMinute;
    final length = base.end.difference(base.start).inMinutes;
    final dayStart = DateTime(
      widget.day.year,
      widget.day.month,
      widget.day.day,
    );
    final dayEnd = DateTime(dayStart.year, dayStart.month, dayStart.day + 1);
    final start = _shift(base.start, minutes.round());
    // Keep the full report inside the day.
    final latest = _shift(dayEnd, -length);
    var clampedStart = start;
    if (clampedStart.isBefore(dayStart)) clampedStart = dayStart;
    if (clampedStart.isAfter(latest)) clampedStart = latest;
    final end = _shift(clampedStart, length < 1 ? 1 : length);
    setState(() {
      _dragPreview = resizedReportBlock(
        base,
        newStart: clampedStart,
        newEnd: end,
        snapMinutes: widget.snapMinutes,
      );
    });
  }

  void _updateHandleDrag(DragUpdateDetails details) {
    final base = _dragBase;
    if (base == null) return;
    _dragDy += details.delta.dy;
    final minutes = _dragDy / _dragPxPerMinute;
    final edge = _dragTop ? base.start : base.end;
    // Placement follows the ruler's clock time, so resize in those same
    // coordinates. Adding elapsed time slips an hour across a clock change.
    var shifted = DateTime(
      edge.year,
      edge.month,
      edge.day,
      edge.hour,
      edge.minute,
      edge.second,
      edge.millisecond,
      edge.microsecond + (minutes * 60000000).round(),
    );
    // Never move an edge somewhere the lane cannot draw it: the chip stops
    // at the grid boundary and that boundary is what a release commits.
    if (_dragTop && shifted.isBefore(_gridStart)) shifted = _gridStart;
    if (!_dragTop && shifted.isAfter(_gridEnd)) shifted = _gridEnd;
    final preview = resizedReportBlock(
      base,
      newStart: _dragTop ? shifted : null,
      newEnd: _dragTop ? null : shifted,
      snapMinutes: widget.snapMinutes,
    );
    setState(() => _dragPreview = preview);
  }

  void _endDrag() {
    if (!_dragging) {
      _cancelDrag();
      return;
    }
    final base = _dragBase!;
    final preview = _dragPreview!;
    setState(() {
      _dragBase = null;
      _dragPreview = null;
      _dragInitialPosition = null;
    });
    // A drag that only pushes farther outside the grid changes nothing the
    // user can see, so it must not rewrite the report (that was how a
    // 1:30 AM report could be "updated" without the chip moving).
    if (preview.start == base.start && preview.end == base.end) {
      return;
    }
    widget.onIntervalChanged?.call(base, preview.start, preview.end);
  }

  void _cancelDrag() {
    if (_dragBase == null && _dragPreview == null) return;
    setState(() {
      _dragBase = null;
      _dragPreview = null;
      _dragInitialPosition = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The tinted background must not take pointers: only chips are
    // interactive, everything else belongs to the plan calendar below.
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.16),
                border: Border(
                  left: widget.isRtl
                      ? BorderSide.none
                      : BorderSide(
                          color: scheme.outlineVariant.withValues(alpha: 0.7),
                          width: 1,
                        ),
                  right: widget.isRtl
                      ? BorderSide(
                          color: scheme.outlineVariant.withValues(alpha: 0.7),
                          width: 1,
                        )
                      : BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final height = constraints.maxHeight;
              final minutes = ((widget.endHour - widget.startHour) * 60)
                  .clamp(1, 24 * 60)
                  .toDouble();
              if (!height.isFinite || height <= 0) {
                return const SizedBox.shrink();
              }
              final pxPerMinute = widget.pixelsPerMinute ?? height / minutes;
              // Grid coordinates follow the ruler's wall clock, including on
              // days with a repeated or skipped daylight-saving hour.
              double minuteOfGrid(DateTime time) =>
                  localDayDistance(widget.day, time) * 1440 +
                  time.hour * 60 +
                  time.minute -
                  widget.startHour * 60;
              // Chips that overlap in time fan out a little instead of hiding
              // each other completely (two reports over one stretch happen when
              // an event has more than one accepted entry).
              final laneEnds = <DateTime>[];
              final chips = <Widget>[];
              for (final block in _displayBlocks) {
                var lane = 0;
                while (lane < laneEnds.length &&
                    block.start.isBefore(laneEnds[lane])) {
                  lane++;
                }
                if (lane == laneEnds.length) {
                  laneEnds.add(block.end);
                } else {
                  laneEnds[lane] = block.end;
                }
                // Clamp to the grid's hour range: a block that starts before it
                // (or ends after) keeps the visible part at the right offset.
                // The lane is a whole day tall and the overlay translates it
                // with the plan grid's scroll offset, so no per-chip scroll
                // math is involved.
                final rawStart = minuteOfGrid(block.start);
                final rawEnd = minuteOfGrid(block.end);
                final top = rawStart.clamp(0, minutes).toDouble() * pxPerMinute;
                final bottom =
                    rawEnd.clamp(0, minutes).toDouble() * pxPerMinute;
                final visible = bottom - top;
                final chipHeight = visible < 3 ? 3.0 : visible;
                // A very short report paints a thin bar, but its hit area stays
                // tall enough to tap and to hold two resize circles. The bar
                // stays centered on its real interval; only the grab area grows.
                final hitHeight = math.max(chipHeight, reportChipMinHitHeight);
                final hitTop = top - (hitHeight - chipHeight) / 2;
                // Outside the grid's hours entirely: no chip at all, so an
                // off-range report can never intercept a tap or paint over
                // the header.
                if (hitTop + hitHeight <= 0 || hitTop >= height) continue;
                chips.add(
                  Positioned(
                    top: hitTop,
                    left: lane * 8.0,
                    right: 0,
                    height: hitHeight,
                    child: ReportChip(
                      block: block,
                      color: widget.colorFor(block),
                      timeLabel: reportChipTimeLabel(block),
                      selected: block.displayId == widget.selectedId,
                      // A slice of an overnight recording is clamped to this
                      // day, so resizing it would write a truncated interval
                      // back to the real run. Open it (tap) to correct the
                      // whole recording instead.
                      adjustable:
                          !block.sliced && block.kind != ReportBlockKind.live,
                      visualHeight: chipHeight,
                      onTap: () => widget.onTap(block),
                      onResizeStart: (top) =>
                          _beginHandleDrag(block, top, pxPerMinute),
                      onResizeUpdate: _updateHandleDrag,
                      onResizeEnd: _endDrag,
                      onResizeCancel: _cancelDrag,
                      onMoveStart:
                          block.kind == ReportBlockKind.live || block.sliced
                          ? null
                          : (pos) => _beginMoveDrag(block, pxPerMinute, pos),
                      onMoveUpdate: _updateMoveDrag,
                      onMoveEnd: _endDrag,
                      onMoveCancel: _cancelDrag,
                      moving: _movingId == block.displayId,
                      onPointerSignal: widget.onPointerSignal,
                      onRecord: widget.onRecord == null || !block.recordable
                          ? null
                          : () => widget.onRecord!(block),
                      onDelete: block.kind == ReportBlockKind.live
                          ? null
                          : () => widget.onDeleted?.call(block),
                    ),
                  ),
                );
              }
              return SizedBox.expand(
                child: ClipRect(child: Stack(children: chips)),
              );
            },
          ),
        ),
      ],
    );
  }
}
