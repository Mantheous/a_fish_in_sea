import 'package:a_fish_in_sea/planner/bloc/calendar_cubit.dart';
import 'package:a_fish_in_sea/planner/model/planner_event.dart';
import 'package:a_fish_in_sea/planner/view/calendar_page.dart';
import 'package:a_fish_in_sea/planner/view/calendar_report_lane.dart';
import 'package:a_fish_in_sea/planner/view/report_chip.dart';
import 'package:a_fish_in_sea/reporting/bloc/reporting_cubit.dart';
import 'package:a_fish_in_sea/reporting/model/reported_entry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncfusion_flutter_calendar/calendar.dart';

import '../goldens/golden_app.dart';

PlannerEvent _plan(String id, DateTime start) => PlannerEvent(
  id: id,
  subject: 'Plan $id',
  start: start,
  end: start.add(const Duration(hours: 2)),
);

ReportedEntry _report({
  required String id,
  required DateTime start,
  required DateTime end,
  String? eventId,
}) => ReportedEntry(
  id: id,
  eventId: eventId,
  title: 'Report $id',
  start: start,
  end: end,
  status: ReportStatus.attended,
  auto: false,
);

void main() {
  testWidgets('plan tile stays tappable inside the Plan + Report lane', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    await pumpGoldenPage(tester, const CalendarPage());
    final context = tester.element(find.byType(CalendarPage));
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final start = DateTime(now.year, now.month, now.day, 9);
    context.read<CalendarCubit>().addEvent(_plan('e1', start));
    context.read<ReportingCubit>().upsertEntry(
      day,
      _report(
        id: 'r1',
        eventId: 'e1',
        start: start.add(const Duration(minutes: 5)),
        end: start.add(const Duration(minutes: 50)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('Plan + Report'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    // The report lane owns only the trailing half of the day cell; the plan
    // half must stay outside it, otherwise the lane swallows plan taps.
    final calendarRect = tester.getRect(find.byType(SfCalendar));
    final laneRect = tester.getRect(find.byType(ReportLaneView));
    expect(
      laneRect.left,
      greaterThan(calendarRect.left + calendarRect.width * 0.25),
      reason: 'report lane must not start at the left edge of the grid',
    );
    expect(
      laneRect.width,
      lessThan(calendarRect.width * 0.75),
      reason: 'report lane must not span the whole calendar',
    );

    // Tapping the plan tile must open the event detail, not the report.
    final chipRect = tester.getRect(find.byType(ReportChip));
    expect(
      chipRect.width,
      lessThan(calendarRect.width * 0.75),
      reason: 'a report chip must not span the whole grid width',
    );
    expect(
      chipRect.height,
      lessThan(calendarRect.height * 0.75),
      reason: 'a report chip must not span the whole grid height',
    );

    await tester.tap(find.byKey(const ValueKey('tile:e1')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      find.text('Edit reported entry'),
      findsNothing,
      reason: 'a plan tap must not be routed to the report chip',
    );
    expect(
      find.text('Event details'),
      findsOneWidget,
      reason: 'a plan tap on a reported event opens its detail panel',
    );

    // Leaving Plans mode must actually remove the report appointment: tap an
    // empty slot well outside the report's interval and nothing report-like
    // may open. A stale appointment here reads as a full-cell tap trap.
    await tester.tap(find.byKey(const ValueKey('tile:e1')));
    await tester.pump(const Duration(milliseconds: 200));
    final emptySpot = Offset(
      calendarRect.left + 40,
      calendarRect.top + calendarRect.height * 0.55,
    );
    await tester.tapAt(emptySpot);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.text('Edit reported entry'),
      findsNothing,
      reason: 'stale report appointments must not swallow grid taps',
    );
  });
}
