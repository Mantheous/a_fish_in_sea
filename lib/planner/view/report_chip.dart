import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../service/calendar_report.dart';
import 'plan_tile_drag.dart';

const _liveColor = Color(0xFFFF5252);

/// Smallest vertical hit area a report chip gets. A short report (a few
/// seconds, a zero-minute entry) otherwise paints a 1–3px bar that is
/// impossible to tap, and the resize circles never appear because the chip
/// measures shorter than their 12px floor.
const double reportChipMinHitHeight = 20;

/// One report block inside the Plan + Report lane.
///
/// [visualHeight] is the painted bar height (the reported duration); the
/// widget's own layout height can be taller so the chip stays tappable and
/// its resize circles have room even when the report is only a few minutes.
class ReportChip extends StatelessWidget {
  const ReportChip({
    super.key,
    required this.block,
    required this.color,
    required this.timeLabel,
    required this.selected,
    required this.adjustable,
    required this.visualHeight,
    required this.onTap,
    this.onRecord,
    this.onDelete,
    this.onResizeStart,
    this.onResizeUpdate,
    this.onResizeEnd,
    this.onResizeCancel,
    this.onMoveStart,
    this.onMoveUpdate,
    this.onMoveEnd,
    this.onMoveCancel,
    this.moving = false,
    this.onPointerSignal,
  });

  final ReportBlock block;
  final Color color;
  final String timeLabel;
  final bool selected;
  final bool adjustable;
  final double visualHeight;
  final VoidCallback onTap;

  /// Starts another recording for the report's task. Null hides the chip's
  /// play button; live chips never show it.
  final VoidCallback? onRecord;

  /// Deletes this recorded run without touching the task's other runs.
  final VoidCallback? onDelete;
  final ValueChanged<bool>? onResizeStart;
  final GestureDragUpdateCallback? onResizeUpdate;
  final VoidCallback? onResizeEnd;
  final VoidCallback? onResizeCancel;

  /// Drag the body to move the whole reported interval, exactly like a plan
  /// tile. Null keeps the chip tap/resize only (live recordings).
  final ValueChanged<Offset>? onMoveStart;
  final ValueChanged<Offset>? onMoveUpdate;
  final VoidCallback? onMoveEnd;
  final VoidCallback? onMoveCancel;

  /// True while the body is being dragged, so the pointer keeps the grabbing
  /// cursor and the chip paints as lifted.
  final bool moving;

  /// Optional signal handler for forwarding wheel scrolls to the plan grid.
  final ValueChanged<PointerSignalEvent>? onPointerSignal;

  @override
  Widget build(BuildContext context) {
    final live = block.kind == ReportBlockKind.live;
    final title = block.title.isEmpty ? 'Report' : block.title;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      button: true,
      selected: selected,
      label: '$title · $timeLabel',
      child: PlanTileDragArea(
        enabled: onMoveStart != null,
        onDragStart: onMoveStart,
        onDragUpdate: onMoveUpdate,
        onDragEnd: onMoveEnd,
        onDragCancel: onMoveCancel,
        onPointerSignal: onPointerSignal,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Tooltip(
            message: '$title\n'
                '$timeLabel'
                '${selected && adjustable ? '\nDrag the body to move · drag the white circles to adjust the time' : ''}'
                '${!selected && onRecord != null && !live ? '\nPress ▶ to record another report for this task' : ''}'
                '${selected && onRecord != null && !live ? '\nUse Record again in the report details to record another report' : ''}'
                '${block.sliced ? '\nContinues outside this day — tap to open the whole recording' : ''}',
            waitDuration: const Duration(milliseconds: 500),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hitHeight = constraints.maxHeight;
                final width = constraints.maxWidth;
                final visual = visualHeight.isFinite ? visualHeight : hitHeight;
                // Week view gives each report track half of a day cell. Keep
                // the title visible in that narrow column; only collapse to
                // a color bar when it can't fit even a short label.
                final compact = width.isFinite && width < 44;
                // Text decisions follow the painted bar, not the expanded hit
                // area: a zero-minute report gets circles, but no room for text.
                // A 12px title line plus the 3px top/bottom padding needs
                // ~22px; a second (time) line adds ~17px.
                final showText = !compact && (visual.isInfinite || visual >= 24);
                final showTime = !compact &&
                    (width.isInfinite || width >= 100) &&
                    (visual.isInfinite || visual >= 42);
                // The same threshold as event tiles: below ~12px there is no
                // room for two grabbable circles. Short report chips now carry
                // a taller hit area, so they pass this check too.
                final showHandles = selected &&
                    adjustable &&
                    hitHeight.isFinite &&
                    hitHeight >= 12 &&
                    width.isFinite &&
                    width >= 24;
                // Selected chips hide the play badge: their resize handles own
                // the top edge, and the panel card offers a full Record again
                // button for the report that is now open.
                final showRecord = !live &&
                    block.recordable &&
                    onRecord != null &&
                    !showHandles &&
                    (visual.isInfinite || visual >= 24);
                final compactHandles =
                    compact || (hitHeight.isFinite && hitHeight < 58);
                final tightHandles =
                    compactHandles && hitHeight.isFinite && hitHeight < 40;
                // Center the painted bar inside a taller hit area so the bar
                // still starts exactly at the reported time.
                final visualTop = hitHeight.isFinite && visual.isFinite
                    ? ((hitHeight - visual) / 2).clamp(0.0, hitHeight)
                    : 0.0;
                Widget? content;
                if (showText) {
                  content = Padding(
                    padding: const EdgeInsets.fromLTRB(6, 3, 6, 3),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (live)
                              const Padding(
                                padding: EdgeInsets.only(right: 3),
                                child: Icon(
                                  Icons.fiber_manual_record,
                                  size: 12,
                                  color: _liveColor,
                                ),
                              )
                            else if (showRecord)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _playBadge(),
                              ),
                            if (block.kind == ReportBlockKind.timer)
                              const Padding(
                                padding: EdgeInsets.only(right: 3),
                                child: Icon(
                                  Icons.timer_outlined,
                                  size: 12,
                                  color: Colors.white,
                                ),
                              ),
                            if (block.kind == ReportBlockKind.accepted)
                              const Padding(
                                padding: EdgeInsets.only(right: 3),
                                child: Icon(
                                  Icons.fact_check,
                                  size: 12,
                                  color: Colors.white,
                                ),
                              ),
                            Flexible(
                              child: Text(
                                block.title.isEmpty ? 'Report' : block.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (showTime) ...[
                          const SizedBox(height: 2),
                          Text(
                            timeLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }
                return Stack(
                  // Nothing (the circles included) may paint outside the
                  // chip's hit area.
                  clipBehavior: Clip.hardEdge,
                  children: [
                    Positioned(
                      top: visualTop,
                      left: 0,
                      right: 0,
                      height: visual.isFinite ? visual : null,
                      child: Container(
                        key: ValueKey('report-chip:${block.displayId}'),
                        margin: EdgeInsets.symmetric(
                          vertical: visual >= 6 ? 1 : 0,
                        ),
                        decoration: BoxDecoration(
                          color: live ? color : color.withValues(alpha: 0.75),
                          borderRadius: BorderRadius.circular(6),
                          border: live
                              ? Border.all(color: _liveColor, width: 2)
                              : selected
                              ? Border.all(color: Colors.white, width: 2)
                              : null,
                          boxShadow: moving
                              ? const [
                                  BoxShadow(
                                    color: Colors.black54,
                                    blurRadius: 10,
                                    offset: Offset(0, 3),
                                  ),
                                ]
                              : selected
                              ? const [
                                  BoxShadow(
                                    color: Colors.black38,
                                    blurRadius: 4,
                                    offset: Offset(0, 1),
                                  ),
                                ]
                              : null,
                        ),
                        child: content == null
                            ? const SizedBox.shrink()
                            : ClipRect(child: content),
                      ),
                    ),
                    if (showHandles)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: SizedBox(
                            width: compactHandles ? 40 : 48,
                            child: _resizeHandle(
                              top: true,
                              compact: compactHandles,
                              tight: tightHandles,
                            ),
                          ),
                        ),
                      ),
                    if (showHandles)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: SizedBox(
                            width: compactHandles ? 40 : 48,
                            child: _resizeHandle(
                              top: false,
                              compact: compactHandles,
                              tight: tightHandles,
                            ),
                          ),
                        ),
                      ),
                    if (selected &&
                        onDelete != null &&
                        (hitHeight.isInfinite || hitHeight >= 12) &&
                        (width.isInfinite || width >= 28))
                      Positioned(top: 1, right: 1, child: _deleteBadge()),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Small × on a selected chip. The chip sits on a dense time grid, so the
  /// badge is kept to 16px and overlaid on the top-right corner.
  Widget _deleteBadge() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onDelete,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Tooltip(
          message: 'Delete recorded time',
          child: Semantics(
            button: true,
            label: 'Delete recorded time',
            child: Container(
              key: ValueKey('report-delete:${block.displayId}'),
              width: 16,
              height: 16,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: color, width: 1.5),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 2),
                ],
              ),
              child: Icon(Icons.close, size: 11, color: color),
            ),
          ),
        ),
      ),
    );
  }

  /// Plain white play triangle on a report chip, matching the event tiles'
  /// chromeless record badge. Tapping it starts another recording for the
  /// same task without opening the report's detail.
  Widget _playBadge() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onRecord,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Tooltip(
          message: 'Record another report',
          child: Semantics(
            button: true,
            label: 'Record another report for this task',
            child: SizedBox(
              key: ValueKey('report-play:${block.displayId}'),
              width: 16,
              height: 16,
              child: const Icon(
                Icons.play_arrow,
                size: 16,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// White grab circle centered on the chip's start or end edge, drawn the
  /// same way as the calendar's event resize handles.
  Widget _resizeHandle({
    required bool top,
    required bool compact,
    required bool tight,
  }) {
    final grabHeight = compact ? 20.0 : 28.0;
    final diameter = compact ? 14.0 : 18.0;
    final alignment = top
        ? (tight ? Alignment.topLeft : Alignment.topCenter)
        : (tight ? Alignment.bottomRight : Alignment.bottomCenter);
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onVerticalDragStart: (_) => onResizeStart?.call(top),
      onVerticalDragUpdate: onResizeUpdate,
      onVerticalDragEnd: (_) => onResizeEnd?.call(),
      onVerticalDragCancel: onResizeCancel,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        child: Container(
          height: grabHeight,
          alignment: alignment,
          padding: EdgeInsets.only(
            top: 2,
            bottom: 2,
            left: tight ? 4 : 0,
            right: tight ? 4 : 0,
          ),
          child: Semantics(
            label: top
                ? 'Drag to adjust report start'
                : 'Drag to adjust report end',
            child: Container(
              width: diameter,
              height: diameter,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: color.withValues(alpha: 0.9),
                  width: compact ? 2.5 : 3,
                ),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 3),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
