import 'package:a_fish_in_sea/common/time/time_session.dart';
import 'package:a_fish_in_sea/planner/bloc/calendar_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/feed_cubit.dart';
import 'package:a_fish_in_sea/planner/model/feed.dart';
import 'package:a_fish_in_sea/planner/model/planner_event.dart';
import 'package:a_fish_in_sea/planner/service/event_recording_state.dart';
import 'package:a_fish_in_sea/planner/service/feed_event_merge.dart';
import 'package:a_fish_in_sea/planner/view/event_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../goldens/golden_app.dart';

final _start = DateTime(2026, 10, 20, 9);
final _first = TimeSession(
  id: TimeSession.idFor(
    DateTime(2026, 10, 20, 9, 15),
    DateTime(2026, 10, 20, 9, 40),
  ),
  start: DateTime(2026, 10, 20, 9, 15),
  end: DateTime(2026, 10, 20, 9, 40),
);
final _second = TimeSession(
  id: TimeSession.idFor(
    DateTime(2026, 10, 20, 9, 50),
    DateTime(2026, 10, 20, 10, 5),
  ),
  start: DateTime(2026, 10, 20, 9, 50),
  end: DateTime(2026, 10, 20, 10, 5),
);
final _timerStart = DateTime(2026, 10, 20, 10, 12);

/// A plain planned block with two completed runs and a timer still running.
PlannerEvent _recordedEvent({
  required String id,
  String? feedId,
  String? sourceUid,
}) =>
    PlannerEvent(
      id: id,
      subject: 'Recorded planning',
      start: _start,
      end: _start.add(const Duration(hours: 1)),
      feedId: feedId,
      sourceUid: sourceUid,
      sessions: [_first, _second],
      actualStart: _first.start,
      actualEnd: _second.end,
      timerStartedAt: _timerStart,
    );

void _expectRecordingKept(PlannerEvent moved) {
  expect(moved.sessions, [_first, _second]);
  expect(moved.sessions.map((s) => s.id), [_first.id, _second.id]);
  expect(moved.sessions.first.start, _first.start);
  expect(moved.sessions.first.end, _first.end);
  expect(moved.sessions.last.start, _second.start);
  expect(moved.sessions.last.end, _second.end);
  expect(moved.recordedSessions, [_first, _second]);
  expect(moved.actualStart, _first.start);
  expect(moved.actualEnd, _second.end);
  expect(moved.timerStartedAt, _timerStart);
  expect(moved.isTracking, isTrue);
}

void main() {
  group('carryRecordingState', () {
    test('copies session ids, aggregate span and the running timer', () {
      final target = PlannerEvent(
        id: 'new',
        subject: 'Moved',
        start: _start,
        end: _start.add(const Duration(hours: 1)),
      );
      final carried = carryRecordingState(
        _recordedEvent(id: 'old'),
        target,
      );
      _expectRecordingKept(carried);
      expect(carried.id, 'new');
      expect(target.sessions, isEmpty); // pure: the source copy is untouched
    });

    test('a server response with no recording state clears stale fields', () {
      final serverCopy = PlannerEvent(
        id: 'server',
        subject: 'Moved',
        start: _start,
        end: _start.add(const Duration(hours: 1)),
        sessions: [_first],
        actualStart: _first.start,
        actualEnd: _first.end,
        timerStartedAt: _first.start,
      );
      final carried = carryRecordingState(
        PlannerEvent(
          id: 'old',
          subject: 'Moved',
          start: _start,
          end: _start.add(const Duration(hours: 1)),
        ),
        serverCopy,
      );
      expect(carried.sessions, isEmpty);
      expect(carried.actualStart, isNull);
      expect(carried.actualEnd, isNull);
      expect(carried.timerStartedAt, isNull);
    });

    test('write responses keep the local recording state after a merge', () {
      final serverCopy = PlannerEvent(
        id: 'gcal:created',
        subject: 'Recorded planning',
        start: _start,
        end: _start.add(const Duration(hours: 1)),
        feedId: 'gcal-dest',
        sourceUid: 'created-uid',
      );
      final merged = preserveLocalFieldsOnWrite(
        serverCopy,
        _recordedEvent(id: 'draft'),
      );
      _expectRecordingKept(merged);
      expect(merged.id, 'gcal:created');
    });
  });

  testWidgets(
    'moving a recorded local event to Google keeps both sessions and the timer',
    (tester) async {
      final event = _recordedEvent(id: 'local-event');
      await pumpGoldenPage(
        tester,
        EventEditorForm(existing: event, title: 'Edit event'),
      );
      final editor = tester.element(find.byType(EventEditorForm));
      final calendar = editor.read<CalendarCubit>();
      final feeds = editor.read<FeedCubit>();
      calendar.addEvent(event);
      feeds.addFeed(const Feed(
        id: 'gcal-dest',
        name: 'Work calendar',
        url: 'https://example.com/google',
        kind: FeedKind.google,
        calendarId: 'cal-dest',
        createTasks: false,
      ));

      await tester.pumpAndSettle();
      registerFallbackValue(event);
      final google = feeds.googleService as MockGoogleService;
      PlannerEvent? pushed;
      when(
        () => google.createEvent(
          calendarId: any(named: 'calendarId'),
          feedId: any(named: 'feedId'),
          event: any(named: 'event'),
        ),
      ).thenAnswer((invocation) async {
        pushed = invocation.namedArguments[#event] as PlannerEvent;
        // Server-shaped response: Google knows nothing about recorded time.
        return PlannerEvent(
          id: 'gcal:dest:created',
          subject: 'Recorded planning',
          start: _start,
          end: _start.add(const Duration(hours: 1)),
          feedId: 'gcal-dest',
          sourceUid: 'created-uid',
        );
      });

      await tester.tap(find.text('This device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work calendar').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(pushed, isNotNull);
      _expectRecordingKept(pushed!);
      expect(calendar.byId(event.id), isNull);
      final moved = calendar.state.single;
      expect(moved.id, 'gcal:dest:created');
      expect(moved.feedId, 'gcal-dest');
      _expectRecordingKept(moved);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'moving a recorded Google event to this device keeps both sessions and the timer',
    (tester) async {
      final event = _recordedEvent(
        id: 'gcal-event',
        feedId: 'gcal-src',
        sourceUid: 'src-uid',
      );
      const sourceFeed = Feed(
        id: 'gcal-src',
        name: 'Source calendar',
        url: 'https://example.com/google',
        kind: FeedKind.google,
        calendarId: 'cal-src',
        createTasks: false,
      );
      // Seed the feed before the editor mounts so its picker starts on the
      // Google calendar, as it does when the user opens a real feed event.
      await pumpGoldenPage(
        tester,
        _EditorWithFeed(event: event, feed: sourceFeed),
      );
      final editor = tester.element(find.byType(EventEditorForm));
      final calendar = editor.read<CalendarCubit>();
      final feeds = editor.read<FeedCubit>();
      calendar.addEvent(event);
      await tester.pumpAndSettle();

      final google = feeds.googleService as MockGoogleService;
      final deletedIds = <String>[];
      when(
        () => google.deleteEvent(
          calendarId: any(named: 'calendarId'),
          eventId: any(named: 'eventId'),
        ),
      ).thenAnswer((invocation) async {
        deletedIds.add(invocation.namedArguments[#eventId] as String);
      });

      await tester.tap(find.text('Source calendar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('This device').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(deletedIds, ['src-uid']);
      expect(calendar.byId(event.id), isNull);
      final moved = calendar.state.single;
      expect(moved.id, isNot(event.id));
      expect(moved.feedId, isNull);
      _expectRecordingKept(moved);
      expect(tester.takeException(), isNull);
    },
  );
}

/// Puts [feed] in the provider graph before the editor's `initState` runs.
class _EditorWithFeed extends StatefulWidget {
  final PlannerEvent event;
  final Feed feed;

  const _EditorWithFeed({required this.event, required this.feed});

  @override
  State<_EditorWithFeed> createState() => _EditorWithFeedState();
}

class _EditorWithFeedState extends State<_EditorWithFeed> {
  @override
  void initState() {
    super.initState();
    context.read<FeedCubit>().addFeed(widget.feed);
  }

  @override
  Widget build(BuildContext context) =>
      EventEditorForm(existing: widget.event, title: 'Edit event');
}
