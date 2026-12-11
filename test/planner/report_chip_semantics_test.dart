import 'package:a_fish_in_sea/planner/service/calendar_report.dart';
import 'package:a_fish_in_sea/planner/view/calendar_grid_tracker.dart';
import 'package:a_fish_in_sea/planner/view/report_lane_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ReportBlock _block(DateTime start, Duration length) => ReportBlock(
  displayId: 'report:at:${start.toIso8601String()}',
  title: 'Report',
  start: start,
  end: start.add(length),
  kind: ReportBlockKind.accepted,
  recordable: true,
);

void main() {
  testWidgets('the report chip semantics node is bounded to the chip', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final anchor = GlobalKey();
    final tracker = PlanGridTracker(
      isMounted: () => true,
      timeGridViewportThreshold: 60,
      anchorKey: anchor,
    );
    addTearDown(tracker.dispose);
    final day = DateTime(2026, 10, 20);
    final start = DateTime(2026, 10, 20, 9);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 1200,
          height: 800,
          child: Stack(
            key: anchor,
            children: [
              Positioned.fill(
                child: SingleChildScrollView(
                  child: const SizedBox(width: 1200, height: 800),
                ),
              ),
              Positioned.fill(
                child: ReportLaneOverlay(
                  tracker: tracker,
                  width: 1200,
                  days: [day],
                  startHour: 6,
                  endHour: 24,
                  pixelsPerMinute: 1,
                  snapMinutes: 5,
                  timeRulerWidth: 70,
                  isRtl: false,
                  blocksForDay: (_) => [
                    _block(start, const Duration(minutes: 30)),
                  ],
                  colorFor: (_) => Colors.blue,
                  selectedId: null,
                  onTap: (_) {},
                  onIntervalChanged: (_, __, ___) {},
                ),
              ),
            ],
          ),
        ),
      ),
    );
    tracker.discover(tester.element(find.byType(Stack).first));
    tracker.refreshViewport();
    await tester.pump();

    final chipFinder = find.byKey(
      ValueKey('report-chip:report:at:${start.toIso8601String()}'),
    );
    expect(chipFinder, findsOneWidget);
    final chipRect = tester.getRect(chipFinder);

    // The semantics node exposed for the chip's button.
    final node = tester.getSemantics(
      find.ancestor(of: chipFinder, matching: find.byType(Semantics)).first,
    );
    final semRect = node.rect;
    expect(
      semRect.width,
      lessThanOrEqualTo(chipRect.width + 1),
      reason: 'chip semantics width $semRect vs chip $chipRect',
    );
    expect(
      semRect.height,
      lessThanOrEqualTo(chipRect.height + 1),
      reason: 'chip semantics height $semRect vs chip $chipRect',
    );
    handle.dispose();
  });
}
