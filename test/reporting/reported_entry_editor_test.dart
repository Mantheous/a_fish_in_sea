import 'package:a_fish_in_sea/planner/bloc/settings_cubit.dart';
import 'package:a_fish_in_sea/reporting/bloc/places_cubit.dart';
import 'package:a_fish_in_sea/reporting/bloc/reporting_cubit.dart';
import 'package:a_fish_in_sea/reporting/model/reported_entry.dart';
import 'package:a_fish_in_sea/reporting/view/reported_entry_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';

class _MockStorage extends Mock implements Storage {}

/// The sheet is taller than the default 800x600 test surface, so the
/// action row has to be scrolled into view before it can be tapped.
Future<void> _tapAction(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<ReportingCubit> _openEditor(
  WidgetTester tester, {
  required DateTime day,
  required ReportedEntry entry,
}) async {
  final storage = _MockStorage();
  when(() => storage.read(any())).thenReturn(null);
  when(() => storage.write(any(), any())).thenAnswer((_) async {});
  when(() => storage.delete(any())).thenAnswer((_) async {});
  when(() => storage.clear()).thenAnswer((_) async {});
  HydratedBloc.storage = storage;

  final reporting = ReportingCubit();
  final places = PlacesCubit();
  final settings = SettingsCubit();
  addTearDown(() async {
    await reporting.close();
    await places.close();
    await settings.close();
  });
  reporting.upsertEntry(day, entry);

  await tester.pumpWidget(
    // Providers sit above MaterialApp: the editor opens as a new route,
    // whose context only sees ancestors of the Navigator.
    MultiBlocProvider(
      providers: [
        BlocProvider.value(value: reporting),
        BlocProvider.value(value: places),
        BlocProvider.value(value: settings),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  showReportedEditor(context, day: day, entry: entry),
              child: const Text('open editor'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open editor'));
  await tester.pumpAndSettle();
  return reporting;
}

void main() {
  final day = DateTime(2026, 10, 11);

  ReportedEntry entry() => ReportedEntry(
    id: 'rep:e1',
    eventId: 'e1',
    title: 'Study',
    start: DateTime(2026, 10, 11, 9),
    end: DateTime(2026, 10, 11, 10),
    status: ReportStatus.attended,
  );

  testWidgets('length nudge changes the saved end, not the start', (
    tester,
  ) async {
    final reporting = await _openEditor(tester, day: day, entry: entry());

    expect(find.byKey(const ValueKey('report-time-start')), findsOneWidget);
    expect(find.text('9:00 AM'), findsOneWidget);
    expect(find.text('10:00 AM'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('report-length:+15')));
    await tester.pump();
    expect(find.text('10:15 AM'), findsOneWidget);

    await _tapAction(tester, 'Save');

    final saved = reporting.entriesForDay(day).single;
    expect(saved.start, DateTime(2026, 10, 11, 9));
    expect(saved.end, DateTime(2026, 10, 11, 10, 15));
  });

  testWidgets('shift nudge moves both edges', (tester) async {
    final reporting = await _openEditor(tester, day: day, entry: entry());

    await tester.tap(find.byKey(const ValueKey('report-shift:-5')));
    await tester.pump();
    await _tapAction(tester, 'Save');

    final saved = reporting.entriesForDay(day).single;
    expect(saved.start, DateTime(2026, 10, 11, 8, 55));
    expect(saved.end, DateTime(2026, 10, 11, 9, 55));
  });

  testWidgets('status chip changes the saved status', (tester) async {
    final reporting = await _openEditor(tester, day: day, entry: entry());

    await tester.tap(find.byKey(const ValueKey('report-status:partial')));
    await tester.pump();
    await _tapAction(tester, 'Save');

    expect(
      reporting.entriesForDay(day).single.status,
      ReportStatus.partial,
    );
  });

  testWidgets('cancel leaves the stored entry untouched', (tester) async {
    final reporting = await _openEditor(tester, day: day, entry: entry());

    await tester.tap(find.byKey(const ValueKey('report-shift:+15')));
    await tester.pump();
    await _tapAction(tester, 'Cancel');

    final saved = reporting.entriesForDay(day).single;
    expect(saved.start, DateTime(2026, 10, 11, 9));
    expect(saved.end, DateTime(2026, 10, 11, 10));
  });

  testWidgets('delete removes the entry', (tester) async {
    final reporting = await _openEditor(tester, day: day, entry: entry());

    await _tapAction(tester, 'Delete');

    expect(reporting.entriesForDay(day), isEmpty);
  });
}
