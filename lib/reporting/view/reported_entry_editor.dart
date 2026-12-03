import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../bloc/places_cubit.dart';
import '../bloc/reporting_cubit.dart';
import '../model/reported_entry.dart';
import 'report_time_editor.dart';

Future<void> showReportedEditor(
  BuildContext context, {
  required DateTime day,
  required ReportedEntry entry,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
      ),
      child: _ReportedEditorSheet(day: day, entry: entry),
    ),
  );
}

/// Correction sheet for a manual report.
///
/// The circular dial this used to open made a five-minute fix a precision
/// drag and hid the calendar behind a sheet. It now carries the same
/// [ReportTimeEditor] the calendar panel uses — explicit start/end fields
/// and one-tap nudges — so the same correction looks and behaves the same
/// wherever the user starts it.
class _ReportedEditorSheet extends StatefulWidget {
  final DateTime day;
  final ReportedEntry entry;

  const _ReportedEditorSheet({required this.day, required this.entry});

  @override
  State<_ReportedEditorSheet> createState() => _ReportedEditorSheetState();
}

class _ReportedEditorSheetState extends State<_ReportedEditorSheet> {
  late final TextEditingController _title;
  late ReportStatus _status;
  late DateTime _start;
  late DateTime _end;
  late String? _placeId;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.entry.title);
    _status = widget.entry.status;
    _start = widget.entry.start;
    _end = widget.entry.end;
    _placeId = widget.entry.placeId;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final places = context.watch<PlacesCubit>().state;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Edit reported entry',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            ReportTimeEditor(
              start: _start,
              end: _end,
              onChanged: (start, end) => setState(() {
                _start = start;
                _end = end;
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              decoration: const InputDecoration(
                labelText: 'Title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Marked as',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            const SizedBox(height: 4),
            ReportStatusSelector(
              status: _status,
              onChanged: (v) => setState(() => _status = v),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _placeId,
              decoration: const InputDecoration(
                labelText: 'Place',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(value: null, child: Text('No place')),
                for (final place in places)
                  DropdownMenuItem(value: place.id, child: Text(place.name)),
              ],
              onChanged: (v) => setState(() => _placeId = v),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    context.read<ReportingCubit>().deleteEntry(
                      widget.day,
                      widget.entry.id,
                    );
                    Navigator.of(context).pop();
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('Delete'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    var end = _end;
                    if (!end.isAfter(_start)) {
                      // Keep the selected wall time across a day boundary.
                      end = DateTime(
                        _start.year,
                        _start.month,
                        _start.day + 1,
                        _end.hour,
                        _end.minute,
                        _end.second,
                        _end.millisecond,
                        _end.microsecond,
                      );
                    }
                    context.read<ReportingCubit>().upsertEntry(
                      widget.day,
                      widget.entry.copyWith(
                        title: _title.text.trim().isEmpty
                            ? widget.entry.title
                            : _title.text.trim(),
                        placeId: _placeId,
                        clearPlaceId: _placeId == null,
                        start: _start,
                        end: end,
                        status: _status,
                      ),
                    );
                    Navigator.of(context).pop();
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
