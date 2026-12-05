import 'package:a_fish_in_sea/common/undo/undo_cubit.dart';
import 'package:a_fish_in_sea/reporting/bloc/reporting_cubit.dart';
import 'package:a_fish_in_sea/reporting/model/reported_entry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:mocktail/mocktail.dart';

class _MockStorage extends Mock implements Storage {}

void main() {
  setUp(() {
    final storage = _MockStorage();
    when(() => storage.read(any())).thenReturn(null);
    when(() => storage.write(any(), any())).thenAnswer((_) async {});
    when(() => storage.delete(any())).thenAnswer((_) async {});
    when(() => storage.clear()).thenAnswer((_) async {});
    HydratedBloc.storage = storage;
  });

  ReportedEntry entry(int i) => ReportedEntry(
    id: 'rep:$i',
    title: 'Entry $i',
    start: DateTime(2026, 12, 5, 8).add(Duration(minutes: 10 * i)),
    end: DateTime(2026, 12, 5, 8, 30).add(Duration(minutes: 10 * i)),
    status: ReportStatus.attended,
    auto: false,
  );

  test('undo keeps more than fifteen mixed report edits', () async {
    final reporting = ReportingCubit();
    final undo = UndoCubit();
    addTearDown(() async {
      await reporting.close();
      await undo.close();
    });
    final day = DateTime(2026, 12, 5);

    // Twenty separate user actions, the way a correction session looks:
    // add an entry, then keep fixing its times.
    for (var i = 0; i < 20; i++) {
      reporting.upsertEntry(day, entry(0));
    }
    expect(reporting.entriesForDay(day), hasLength(1));
    expect(undo.canUndo, isTrue);

    var undone = 0;
    while (undo.canUndo) {
      undo.undo();
      undone++;
    }
    // Depth is 100, so all twenty steps must be there — the old cap of 15
    // is exactly what made "undo the thing I just did" unreliable.
    expect(undone, 20);
    expect(reporting.entriesForDay(day), isEmpty);
  });

  test("undo reverts a report's corrected time, not the whole day",
      () async {
    final reporting = ReportingCubit();
    final undo = UndoCubit();
    addTearDown(() async {
      await reporting.close();
      await undo.close();
    });
    final day = DateTime(2026, 12, 5);

    reporting.upsertEntry(day, entry(0));
    reporting.upsertEntry(day, entry(1));

    final corrected = reporting
        .entriesForDay(day)
        .firstWhere((e) => e.id == 'rep:0')
        .copyWith(end: DateTime(2026, 12, 5, 9, 15));
    reporting.upsertEntry(day, corrected);

    undo.undo();

    final after = reporting.entriesForDay(day);
    expect(after, hasLength(2));
    expect(
      after.firstWhere((e) => e.id == 'rep:0').end,
      DateTime(2026, 12, 5, 8, 30),
    );
    expect(after.any((e) => e.id == 'rep:1'), isTrue);
  });
}
