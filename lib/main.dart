import 'dart:async';
import 'dart:ui' as ui;

import 'package:a_fish_in_sea/anki/anki_reports.dart';
import 'package:a_fish_in_sea/anki/anki_reports_cubit.dart';
import 'package:a_fish_in_sea/common/persistence/legacy_minified_keys.dart';
import 'package:a_fish_in_sea/common/persistence/boot_recovery.dart';
import 'package:a_fish_in_sea/common/persistence/tolerant_hydrated_storage.dart';
import 'package:a_fish_in_sea/common/time/local_date.dart';
import 'package:a_fish_in_sea/common/undo/undo_cubit.dart';
import 'package:a_fish_in_sea/common/usage/usage_log.dart';
import 'package:a_fish_in_sea/common/usage/usage_reporter.dart';
import 'package:a_fish_in_sea/finances/bloc/plaid_cubit.dart';
import 'package:a_fish_in_sea/finances/bloc/transactions_cubit.dart';
import 'package:a_fish_in_sea/finances/bloc/waterfall_cubit.dart';
import 'package:a_fish_in_sea/demo/demo_cubit.dart';
import 'package:a_fish_in_sea/navigation/bloc/navigation_cubit.dart';
import 'package:a_fish_in_sea/navigation/view/planner_shell.dart';
import 'package:a_fish_in_sea/nodes/bloc/goals_view_cubit.dart';
import 'package:a_fish_in_sea/nodes/bloc/node_cubit.dart';
import 'package:a_fish_in_sea/nodes/service/recurring_goal_coordinator.dart';
import 'package:a_fish_in_sea/nodes/bloc/schedule_prefs_cubit.dart';
import 'package:a_fish_in_sea/nodes/model/node.dart';
import 'package:a_fish_in_sea/planner/bloc/calendar_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/calendar_draft_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/calendar_panel_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/calendar_visibility_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/feed_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/settings_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/tasks_tab_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/assignment_estimates_cubit.dart';
import 'package:a_fish_in_sea/planner/bloc/assignment_rules_cubit.dart';
import 'package:a_fish_in_sea/planner/model/assignment_rule.dart';
import 'package:a_fish_in_sea/planner/bloc/tasks_view_options_cubit.dart';
import 'package:a_fish_in_sea/planner/service/canvas_service.dart';
import 'package:a_fish_in_sea/planner/service/google_calendar_service.dart';
import 'package:a_fish_in_sea/planner/service/ical_service.dart';
import 'package:a_fish_in_sea/planner/service/event_reminders.dart';
import 'package:a_fish_in_sea/reporting/bloc/places_cubit.dart';
import 'package:a_fish_in_sea/reporting/bloc/reporting_cubit.dart';
import 'package:a_fish_in_sea/reporting/bloc/tracking_cubit.dart';
import 'package:a_fish_in_sea/sync/auth_cubit.dart';
import 'package:a_fish_in_sea/sync/view/account_transition_gate.dart';
import 'package:a_fish_in_sea/sync/sync_client.dart';
import 'package:a_fish_in_sea/sync/sync_engine.dart';
import 'package:a_fish_in_sea/sync/sync_meta_cubit.dart';
import 'package:a_fish_in_sea/sync/view/auth/auth_gate.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive/hive.dart';
import 'package:hydrated_bloc/hydrated_bloc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Content-free error type logging: the log records the exception class
  // name only (never the message/stack) and is capped on device.
  FlutterError.onError = (details) {
    UsageLog.instance.error('flutter', details.exception);
    FlutterError.presentError(details);
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    UsageLog.instance.error('uncaught', error);
    return false;
  };
  tzdata.initializeTimeZones();
  await _initPersistentStorage();
  await UsageLog.instance.open();
  BootRecovery.instance.reportToUsageLog();
  runApp(const MyApp());
}

/// Opens the hydrated box once. On web we own the Hive box so the one-time
/// recovery of pre-minified-key payloads can share the same per-key readable
/// snapshot used by HydratedBloc (a second handle would keep its own cache).
Future<void> _initPersistentStorage() async {
  if (kIsWeb) {
    // Lazy open: Hive's web backend reads only the key set here. An eager
    // openBox issues one IndexedDB getAll() for every value, so a single
    // unreadable blob rejects the whole box before runApp() (issue #324).
    final lazyBox = await Hive.openLazyBox<dynamic>('hydrated_box');
    final snapshot = await readHydratedEntriesPerKey(
      keys: lazyBox.keys.cast<Object>(),
      read: (key) => lazyBox.get(key),
      onSkipped: BootRecovery.instance.record,
    );
    Future<void> write(Object key, Object? value) => lazyBox.put(key, value);
    // HydratedStorage takes a Box, whose read is synchronous. Feed it the
    // readable values instead; writes still reach the same box for keys
    // that loaded, never for a skipped one.
    final storage = TolerantHydratedStorage(
      snapshot,
      writer: write,
      deleter: lazyBox.delete,
    );
    // Payloads written by release builds before the stable keys landed sit
    // under `minified:<compiler name>`; a deploy renames those classes and
    // orphaned the Tasks views/rules, calendar visibility, and session.
    try {
      final recovered = await migrateLegacyHydratedKeysFrom(
        SnapshotHydratedBox(snapshot, write),
      );
      if (recovered.isNotEmpty) {
        debugPrint('[persistence] recovered legacy prefs: $recovered');
      }
    } catch (error) {
      // Recovery is best-effort: a damaged box must never block boot.
      debugPrint('[persistence] legacy prefs recovery skipped: $error');
    }
    // ignore: invalid_use_of_visible_for_testing_member
    HydratedBloc.storage = storage;
    return;
  }
  HydratedBloc.storage = await HydratedStorage.build(
    storageDirectory: await getApplicationDocumentsDirectory(),
  );
  // The usage log is a separate Hive box outside HydratedBloc (a corrupt
  // telemetry row must never reset user data). HydratedBloc uses a private
  // Hive instance, so initialize the global one for `usage_log`.
  Hive.init((await getApplicationDocumentsDirectory()).path);
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => UndoCubit(), lazy: false),
        // Demo mode is intentionally NOT hydrated: it must never persist.
        BlocProvider(create: (_) => DemoCubit()),
        BlocProvider(create: (_) => NavigationCubit()),
        // Goals-page view state (view, search, filter, graph folding) kept
        // above the page so switching tabs and coming back shows the same
        // page. Never hydrated: view state, not data.
        BlocProvider(create: (_) => GoalsViewCubit()),
        BlocProvider(create: (_) => SettingsCubit()),
        // Auth owns the sync-server identity. The SyncClient closure reads
        // Settings/Auth state lazily (same pattern as FeedCubit.proxyBase).
        BlocProvider(create: (context) {
          AuthCubit? ref;
          final client = SyncClient(
            serverBase: () =>
                context.read<SettingsCubit>().state.icalProxyBase,
            accessToken: () => ref?.state.accessToken,
            refreshAccessToken: () =>
                ref?.refreshAccessToken() ?? Future.value(null),
            sessionGeneration: () => ref?.sessionGeneration ?? 0,
          );
          ref = AuthCubit(client: () => client);
          SyncAuth.tokenProvider = () => ref?.state.accessToken;
          SyncAuth.refreshProvider =
              () => ref?.refreshAccessToken() ?? Future.value(null);
          SyncAuth.sessionGenerationProvider = () => ref?.sessionGeneration ?? 0;
          return ref;
        }),
        BlocProvider(create: (_) => SyncMetaCubit()),
        BlocProvider(create: (_) => NodeCubit()),
        // Live memorization progress from the Anki add-on. Reads the
        // add-on's daily history, then writes only counts that changed
        // (silent, so synced data never lands in undo history).
        BlocProvider(
          lazy: false,
          create: (context) {
            final auth = context.read<AuthCubit>();
            final settings = context.read<SettingsCubit>();
            final client = auth.syncClient;
            return AnkiReportsCubit(
              fetch: () {
                final end = localDay(DateTime.now());
                return fetchAnkiReport(
                  client,
                  start: shiftLocalDay(end, -399),
                  end: end,
                );
              },
              nodes: context.read<NodeCubit>(),
              isSignedIn: () => auth.state.isSignedIn,
              firstDayOfWeek: () => settings.state.firstDayOfWeek,
              authChanges:
                  auth.stream.map((s) => s.isSignedIn).distinct(),
            );
          },
        ),
        BlocProvider(create: (_) => TransactionsCubit()),
        BlocProvider(create: (_) => PlaidCubit()),
        BlocProvider(
          create: (context) => WaterfallCubit(
            nodeCubit: context.read<NodeCubit>(),
            transactionsCubit: context.read<TransactionsCubit>(),
            plaidCubit: context.read<PlaidCubit>(),
          ),
        ),
        BlocProvider(create: (_) => CalendarCubit()),
        BlocProvider(create: (_) => CalendarVisibilityCubit()),
        BlocProvider(create: (_) => CalendarDraftCubit()),
        BlocProvider(create: (_) => TasksTabCubit()),
        BlocProvider(create: (_) => CalendarPanelCubit()),
        BlocProvider(create: (_) => SchedulePrefsCubit()),
        BlocProvider(create: (_) => AssignmentRulesCubit()),
        BlocProvider(create: (_) => AssignmentEstimatesCubit(), lazy: false),
        BlocProvider(create: (_) => TasksViewOptionsCubit()),
        BlocProvider(create: (_) => PlacesCubit()),
        BlocProvider(create: (_) => TrackingCubit()),
        BlocProvider(create: (_) => ReportingCubit()),
        BlocProvider(
          create: (context) => FeedCubit(
            calendarCubit: context.read<CalendarCubit>(),
            nodeCubit: context.read<NodeCubit>(),
            icalService: IcalService(),
            googleService: GoogleCalendarService(
              baseUrl: () =>
                  context.read<SettingsCubit>().state.icalProxyBase,
              userId: () => context.read<PlaidCubit>().state.userId,
              authToken: () =>
                  context.read<AuthCubit>().state.accessToken,
              refreshAccessToken: () =>
                  context.read<AuthCubit>().refreshAccessToken(),
              sessionGeneration: () =>
                  context.read<AuthCubit>().sessionGeneration,
            ),
            proxyBase: () =>
                context.read<SettingsCubit>().state.icalProxyBase,
            syncClient: context.read<AuthCubit>().syncClient,
            assignmentRulesProvider: () {
              try {
                return context.read<AssignmentRulesCubit>().state;
              } catch (_) {
                return const <AssignmentRule>[];
              }
            },
            estimatesCubit: context.read<AssignmentEstimatesCubit>(),
            canvasService: CanvasService(
              baseUrl: () =>
                  context.read<SettingsCubit>().state.icalProxyBase,
              userId: () => context.read<PlaidCubit>().state.userId,
              authToken: () =>
                  context.read<AuthCubit>().state.accessToken,
              refreshAccessToken: () =>
                  context.read<AuthCubit>().refreshAccessToken(),
              sessionGeneration: () =>
                  context.read<AuthCubit>().sessionGeneration,
            ),
          ),
        ),
        RepositoryProvider(
          create: (context) => SyncEngine(
            client: context.read<AuthCubit>().syncClient,
            auth: context.read<AuthCubit>(),
            meta: context.read<SyncMetaCubit>(),
            events: context.read<CalendarCubit>(),
            feeds: context.read<FeedCubit>(),
            nodes: context.read<NodeCubit>(),
            transactions: context.read<TransactionsCubit>(),
            places: context.read<PlacesCubit>(),
            reporting: context.read<ReportingCubit>(),
            tracking: context.read<TrackingCubit>(),
            settings: context.read<SettingsCubit>(),
            waterfall: context.read<WaterfallCubit>(),
            plaid: context.read<PlaidCubit>(),
          ),
        ),
      ],
      child: const _SyncBootstrap(),
    );
  }
}

/// Boots the sync engine once (first pull if signed in) and keeps it live:
/// the 5-minute background timer plus a debounced sync on local mutations.
class _SyncBootstrap extends StatefulWidget {
  const _SyncBootstrap();

  @override
  State<_SyncBootstrap> createState() => _SyncBootstrapState();
}

class _SyncBootstrapState extends State<_SyncBootstrap>
    with WidgetsBindingObserver {
  // Saved in initState: context.read in dispose() is unsafe once the
  // element is deactivated (crashed test teardown and hot restart).
  SyncEngine? _engine;
  RecurringGoalCoordinator? _goalLinks;
  UsageReporter? _usage;

  /// Feed ids seen on the last node/feed change, so a removed class can
  /// be dropped from the learned assignment data.
  bool _estimatesScheduled = false;

  /// The learned effort index is derived data over the whole node list, so
  /// rebuilding it synchronously on every checkbox tap puts O(N) work on
  /// the tap's UI frame (phone hang on check-off). Coalesce rapid edits
  /// into one post-frame rebuild: the tap paints first, estimates land a
  /// frame later. Idempotent pure function, so coalescing loses nothing.
  void _scheduleEstimatesRebuild() {
    if (_estimatesScheduled) return;
    _estimatesScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _estimatesScheduled = false;
      if (!mounted) return;
      try {
        context
            .read<AssignmentEstimatesCubit>()
            .rebuildFrom(context.read<NodeCubit>().state);
      } catch (_) {}
    });
  }

  @override
  void initState() {
    super.initState();
    _goalLinks = RecurringGoalCoordinator(context.read<NodeCubit>(),
        context.read<CalendarCubit>(), context.read<TransactionsCubit>());
    _engine = context.read<SyncEngine>();
    // Unreadable sync meta means no cursor/hashes/account snapshots: a pull
    // would look at unsynced local edits as deletions. Boot anyway, but do
    // not let the first automatic sync clobber them (issue #324).
    _engine!.boot(
      allowInitialPull: !BootRecovery.instance.syncMetaUnreadable,
    );
    if (BootRecovery.instance.syncMetaUnreadable) {
      _engine!.holdNextAutoPull();
    }
    _engine!.startAutoSync();
    _engine!.startAutoSyncOnChanges();
    WidgetsBinding.instance.addObserver(this);
    _usage = UsageReporter(
      auth: context.read<AuthCubit>(),
      client: context.read<AuthCubit>().syncClient,
    )..start();
    UsageLog.instance.enterScreen(
      context.read<AuthCubit>().state.isSignedIn ? 'home' : 'auth',
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _usage?.stop();
    _goalLinks?.dispose();
    _engine?.stopAutoSyncOnChanges();
    _engine?.stopAutoSync();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _usage?.pause();
        break;
      case AppLifecycleState.resumed:
        _usage?.resume();
        try {
          context.read<AnkiReportsCubit>().refresh();
        } catch (_) {}
        // Pick up changes another client (or an agent writing through the
        // API/MCP) made while this window was in the background.
        unawaited(_engine?.syncOnResume() ?? Future<void>.value());
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep the learned "how long does this kind of assignment take, and
    // when do I usually start it" index in step with the node list. The
    // rebuild is a pure function of the nodes, so it is idempotent and
    // safe to run on every change.
    return MultiBlocListener(
      listeners: [
        BlocListener<AuthCubit, AuthState>(
          listenWhen: (a, b) => a.isSignedIn != b.isSignedIn,
          listener: (context, auth) {
            UsageLog.instance.enterScreen(auth.isSignedIn ? 'home' : 'auth');
          },
        ),
        BlocListener<NavigationCubit, PlannerPage>(
          listener: (context, page) {
            UsageLog.instance.enterScreen(page.name);
          },
        ),
        BlocListener<NodeCubit, List<Node>>(
          listenWhen: (a, b) => !identical(a, b),
          listener: (context, nodes) {
            _scheduleEstimatesRebuild();
          },
        ),
      ],
      child: MaterialApp(
        builder: (context, child) => AccountTransitionGate(
          child: BootRecoveryNotice(child: child!),
        ),
        scaffoldMessengerKey: EventReminderService.messengerKey,
        debugShowCheckedModeBanner: false,
        title: 'a fish in sea',
        theme: ThemeData(
          colorSchemeSeed: Colors.teal,
          useMaterial3: true,
          brightness: Brightness.light,
        ),
        darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal,
          useMaterial3: true,
          brightness: Brightness.dark,
        ),
        home: const AuthGate(child: PlannerShell()),
      ),
    );
  }
}
