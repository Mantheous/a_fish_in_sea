import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_calendar/calendar.dart';

import '../../common/time/local_date.dart';
import '../model/color_prefs.dart';
import '../model/planner_event.dart';
import 'event_colors.dart';

class PlannerCalendarDataSource extends CalendarDataSource {
  List<PlannerEvent> _events;
  Map<String, Color> feedColors;
  Map<String, Color>? colorCache;

  /// Fallback color choices when an appointment has no cached color.
  final ColorPrefs prefs;

  PlannerCalendarDataSource(
    this._events,
    this.feedColors, [
    this.colorCache,
    this.prefs = const ColorPrefs(),
  ]) {
    _events = _IndexedAppointments(_events);
    appointments = _events;
  }

  List<PlannerEvent> get events => _events;

  bool matches(
    List<PlannerEvent> nextEvents,
    Map<String, Color> nextFeedColors,
    Map<String, Color>? nextColorCache,
  ) {
    if (identical(_events, nextEvents) &&
        mapEquals(feedColors, nextFeedColors) &&
        mapEquals(colorCache, nextColorCache)) {
      return true;
    }
    if (listEquals(_events, nextEvents) &&
        mapEquals(feedColors, nextFeedColors) &&
        mapEquals(colorCache, nextColorCache)) {
      return true;
    }
    return false;
  }

  void update(
    List<PlannerEvent> nextEvents,
    Map<String, Color> nextFeedColors, [
    Map<String, Color>? nextColorCache,
  ]) {
    if (matches(nextEvents, nextFeedColors, nextColorCache)) return;
    final previous = {for (final event in _events) event.id: event};
    final next = {for (final event in nextEvents) event.id: event};
    final removed = <PlannerEvent>[
      for (final event in _events)
        if (next[event.id] != event) event,
    ];
    final added = <PlannerEvent>[
      for (final event in nextEvents)
        if (previous[event.id] != event) event,
    ];
    // Color-only updates affect Syncfusion's internal appointment copies.
    final colorsChanged =
        !mapEquals(feedColors, nextFeedColors) ||
        _events.any(
          (event) =>
              next.containsKey(event.id) &&
              colorCache?[event.id] != nextColorCache?[event.id],
        );
    _events = _IndexedAppointments(nextEvents);
    feedColors = nextFeedColors;
    colorCache = nextColorCache;
    appointments = _events;
    // Syncfusion resolves a removal with `appointments.indexOf(event)`, and
    // `_events` is already the *next* list here, so a removed appointment can
    // never be found. Leave it to the library and the stale appointment stays
    // in the calendar: invisible but still hit-testable, swallowing taps
    // (report blocks turning into full-cell tap traps after leaving Plans
    // mode). Additions are safe — those objects are in `nextEvents`.
    if (colorsChanged || removed.isNotEmpty || added.length > 32) {
      notifyListeners(CalendarDataSourceAction.reset, nextEvents);
    } else if (added.isNotEmpty) {
      notifyListeners(CalendarDataSourceAction.add, added);
    }
  }

  /// Maps a dragged occurrence back onto our event model. Syncfusion calls
  /// this when a drag starts and ends; without it the drag callbacks
  /// receive null and drops silently do nothing.
  @override
  dynamic convertAppointmentToObject(
    dynamic customData,
    Appointment appointment,
  ) {
    if (customData is! PlannerEvent) return customData;
    return customData.copyWith(
      start: appointment.startTime,
      end: appointment.endTime,
      allDay: appointment.isAllDay,
    );
  }

  @override
  DateTime getStartTime(int index) => _events[index].start;

  @override
  DateTime getEndTime(int index) {
    final event = _events[index];
    if (event.allDay && !event.end.isAfter(event.start)) {
      return shiftLocalDay(event.start, 1);
    }
    return event.end;
  }

  @override
  bool isAllDay(int index) => _events[index].allDay;

  @override
  String getSubject(int index) => _events[index].subject;

  @override
  String? getNotes(int index) => _events[index].notes;

  @override
  String? getLocation(int index) => _events[index].location;

  @override
  String getRecurrenceRule(int index) {
    final rule = _events[index].recurrenceRule;
    // Syncfusion 29.2.11 dispatches any rule containing WEEKLY to a weekly
    // expander that asserts when no BYDAY clause carries a weekday code
    // (recurrence_helper.dart:331/344), blanking the Calendar frame. Guard
    // only that exact shape. The app's editor subset (RepeatConfig.tryParse)
    // rejects many rules the widget supports — INTERVAL > 1, monthly ordinal
    // BYDAY/BYSETPOS — so it must not decide what the renderer may show.
    // Display-only: the stored event and rule are never changed.
    return _weeklyWithoutByDay(rule) ? '' : rule;
  }

  @override
  Object? getId(int index) => _events[index].id;

  @override
  Color getColor(int index) {
    final event = _events[index];
    final hit = colorCache?[event.id];
    if (hit != null) return hit;
    return resolveEventColor(event, feedColors, prefs);
  }
}

/// Mirrors Syncfusion's own crash condition: the rule reaches the weekly
/// expander, but `_findWeeklyRule` finds no BYDAY clause, or that first clause
/// has none of SU/MO/TU/WE/TH/FR/SA. The dispatcher checks `DAILY` before
/// `WEEKLY`, so a rule carrying both is handled by the daily expander and must
/// pass through untouched. Case and `;` splitting match the engine, so every
/// other rule — including imported grammar the editor cannot parse — is left
/// alone. Display-only: this never mutates the stored event or rule.
bool _weeklyWithoutByDay(String rule) {
  if (rule.contains('DAILY') || !rule.contains('WEEKLY')) return false;
  const weekdayCodes = <String>['SU', 'MO', 'TU', 'WE', 'TH', 'FR', 'SA'];
  for (final part in rule.split(';')) {
    if (!part.contains('BYDAY')) continue;
    // `_findWeeklyRule` breaks at the first BYDAY clause; later duplicates are
    // never read. `FREQ=WEEKLY;BYDAY=;BYDAY=MO` still asserts on the empty
    // first clause, so decide from that clause alone.
    return !weekdayCodes.any(part.contains);
  }
  return true;
}

/// Syncfusion converts each custom appointment by calling
/// `dataSource.appointments.indexOf(event)`. A normal list makes every
/// reset quadratic, including opening a calendar with years of imports.
/// Identity lookup preserves the custom event objects used by drag/tap.
class _IndexedAppointments extends ListBase<PlannerEvent> {
  final List<PlannerEvent> _items;
  Map<PlannerEvent, int>? _indices;

  _IndexedAppointments(List<PlannerEvent> events) : _items = List.of(events);

  @override
  int get length => _items.length;

  @override
  set length(int value) {
    _indices = null;
    _items.length = value;
  }

  @override
  PlannerEvent operator [](int index) => _items[index];

  @override
  void operator []=(int index, PlannerEvent value) {
    _indices = null;
    _items[index] = value;
  }

  // Native drag/drop edits the data source before calling onDragEnd. Keep
  // its working list mutable, separate from the immutable cubit snapshot.
  @override
  void add(PlannerEvent value) {
    _indices = null;
    _items.add(value);
  }

  @override
  void addAll(Iterable<PlannerEvent> iterable) {
    _indices = null;
    _items.addAll(iterable);
  }

  @override
  int indexOf(Object? element, [int start = 0]) {
    final indices = _indices ??= _buildIndices();
    final index = indices[element];
    if (index != null && index >= start) return index;
    // Retain List equality semantics for equal copies and nonzero starts.
    return element is PlannerEvent ? _items.indexOf(element, start) : -1;
  }

  Map<PlannerEvent, int> _buildIndices() {
    final indices = Map<PlannerEvent, int>.identity();
    for (var i = 0; i < length; i++) {
      indices.putIfAbsent(this[i], () => i);
    }
    return indices;
  }
}
