import '../model/planner_event.dart';

/// Carries device-owned recording state from [source] onto [target].
///
/// Moving an event creates a fresh row and deletes the original. Google
/// write responses are server-shaped and omit this state too. Copy the
/// stored fields verbatim — session ids and timestamps, the legacy
/// aggregate span, and an in-flight timer — so the surviving event keeps
/// exactly the same recorded history. Null source fields clear the target,
/// which keeps this safe to apply to a server copy.
PlannerEvent carryRecordingState(
  PlannerEvent source,
  PlannerEvent target,
) =>
    target.copyWith(
      sessions: source.sessions,
      actualStart: source.actualStart,
      clearActualStart: source.actualStart == null,
      actualEnd: source.actualEnd,
      clearActualEnd: source.actualEnd == null,
      timerStartedAt: source.timerStartedAt,
      clearTimerStartedAt: source.timerStartedAt == null,
    );
