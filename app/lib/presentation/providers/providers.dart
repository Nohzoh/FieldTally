import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/build_info.dart';
import '../../data/changelog/changelog_service.dart';
import '../../data/db/database.dart';
import '../../data/files/export_file_picker.dart';
import '../../data/notifications/notification_service.dart';
import '../../data/parsing/ingress_tsv_parser.dart';
import '../../data/registry/counter_registry_service.dart';
import '../../data/repositories/drift_goal_repository.dart';
import '../../data/repositories/drift_pinned_counter_repository.dart';
import '../../data/repositories/drift_settings_repository.dart';
import '../../data/repositories/drift_snapshot_repository.dart';
import '../../data/repositories/drift_widget_instance_counter_repository.dart';
import '../../data/sharing/incoming_share.dart';
import '../../data/updates/play_update_service.dart';
import '../../domain/counter_list.dart';
import '../../domain/counter_pace.dart';
import '../../domain/dashboard.dart';
import '../../domain/guards/import_guards.dart';
import '../../domain/models/changelog_release.dart';
import '../../domain/models/counter_registry.dart';
import '../../domain/models/stat_snapshot.dart';
import '../../domain/models/tracked_counter.dart';
import '../../domain/goal.dart';
import '../../domain/repositories/goal_repository.dart';
import '../../domain/repositories/pinned_counter_repository.dart';
import '../../domain/repositories/settings_repository.dart';
import '../../domain/repositories/snapshot_repository.dart';
import '../../domain/repositories/widget_instance_counter_repository.dart';
import '../../domain/badges_within_reach.dart';
import '../../data/widgets/home_widget_gateway.dart';
import '../../domain/home_widget_summary.dart';
import '../../domain/pace_change.dart';
import '../home_widget_coordinator.dart';
import '../../domain/year_in_review.dart';
import '../../domain/share_card.dart';
import '../../domain/snapshot_changes.dart';
import '../faction.dart';
import '../notification_coordinator.dart';

/// Local database. Overridden with an in-memory one in tests.
final databaseProvider = Provider<FieldTallyDatabase>((ref) {
  final db = FieldTallyDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Screens depend on this interface only, never on Drift (§5.2).
final snapshotRepositoryProvider = Provider<SnapshotRepository>(
  (ref) => DriftSnapshotRepository(ref.watch(databaseProvider)),
);

final parserProvider = Provider((ref) => const IngressTsvParser());

/// Text shared into the app from Ingress (§3.1). Overridden in tests, where no
/// real Android share can be produced.
final incomingShareProvider = Provider<IncomingShareSource>(
  (ref) => const PluginIncomingShareSource(),
);

final importGuardsProvider = Provider((ref) => const ImportGuards());

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => DriftSettingsRepository(ref.watch(databaseProvider)),
);

final counterRegistryServiceProvider = Provider<CounterRegistryService>(
  (ref) =>
      CounterRegistryService(settings: ref.watch(settingsRepositoryProvider)),
);

/// Counter enrichment registry (§3.1.2, §3.1.4).
///
/// Resolves from what is already on the device — the cached copy, or the one
/// bundled at build time. **It never waits on the network**: §3.1.4 makes the
/// fetch a progressive enhancement, so a slow or absent connection must not
/// delay the first frame.
///
/// The refresh is a startup task rather than something [build] fires off, so
/// that building the provider stays free of side effects and a test only
/// touches the network when it means to.
///
/// Cannot fail: a registry that cannot be read only degrades the display,
/// every counter falling back to its raw export label.
class CounterRegistryNotifier extends AsyncNotifier<CounterRegistry> {
  @override
  Future<CounterRegistry> build() =>
      ref.watch(counterRegistryServiceProvider).load();

  /// Fetches a newer registry if the preference allows it and enough time has
  /// passed. Swallows every failure; call it and forget it.
  Future<void> refreshFromNetwork() async {
    final current = state.asData?.value;
    final refreshed = await ref.read(counterRegistryServiceProvider).refresh();

    // Only swap when the fetch actually brought something new, so the UI does
    // not rebuild for nothing on every launch.
    if (current == null || refreshed.updatedAt != current.updatedAt) {
      state = AsyncData(refreshed);
    }
  }

  /// Fetches now, whatever the interval, and reports what happened.
  Future<RegistryCheckOutcome> checkNow() async {
    final check = await ref.read(counterRegistryServiceProvider).checkNow();
    if (check.outcome == RegistryCheckOutcome.updated) {
      state = AsyncData(check.registry);
    }
    return check.outcome;
  }
}

final counterRegistryProvider =
    AsyncNotifierProvider<CounterRegistryNotifier, CounterRegistry>(
      CounterRegistryNotifier.new,
    );

/// Whether the registry may be refreshed over the network (§3.1.4).
/// Absent means enabled, which is the documented default.
final onlineRegistryUpdatesProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.onlineRegistryUpdates)
      .map((value) => value != 'false'),
);

/// Snapshot history, refreshed on its own after every write.
final snapshotsProvider = StreamProvider<List<StoredSnapshot>>(
  (ref) => ref.watch(snapshotRepositoryProvider).watchAll(),
);

/// Whether these snapshots show an agent who has recursed.
///
/// Any of them, rather than the latest: a recursion is never undone, and an
/// imported history can end on a snapshot that does not carry the counter.
bool hasRecursed(Iterable<StatSnapshot> snapshots) => snapshots.any(
  (s) => (s.counters[CounterRegistry.recursionsHeader] ?? 0) > 0,
);

/// The registry with the ladders this agent can climb, null until it is
/// loaded. Whatever reads a badge tier goes through this one rather than
/// [counterRegistryProvider], which knows nothing of the agent.
final agentRegistryProvider = Provider<CounterRegistry?>((ref) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final registry = ref.watch(counterRegistryProvider).asData?.value;

  return registry?.forAgent(
    hasRecursed: hasRecursed([for (final s in snapshots) s.snapshot]),
  );
});

/// Years the history actually touches, newest first (#153).
final recordedYearsProvider = Provider<List<int>>((ref) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final years = {for (final s in snapshots) s.snapshot.recordedAt.year}.toList()
    ..sort((a, b) => b.compareTo(a));
  return years;
});

/// One year, read back from the history on the device (#153).
///
/// Null when the year holds too little to say anything, which the screen
/// reports rather than drawing an empty page.
final yearInReviewProvider = Provider.family<YearInReview?, int>((ref, year) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final registry = ref.watch(agentRegistryProvider);

  return YearInReviewBuilder(registry: registry).build(
    snapshots: [for (final stored in snapshots) stored.snapshot],
    year: year,
  );
});

/// The home screen widget (#154), at arm's length behind an interface so a
/// test can hand it a fake.
final homeWidgetGatewayProvider = Provider<HomeWidgetGateway>(
  (ref) => const PluginHomeWidgetGateway(),
);

/// Phrases what the widget shows and writes it.
final homeWidgetCoordinatorProvider = Provider<HomeWidgetCoordinator>(
  (ref) => HomeWidgetCoordinator(gateway: ref.watch(homeWidgetGatewayProvider)),
);

/// What one widget instance would show right now, from its own counter
/// selection and the history alone (#181) — the same builder `sync` reads
/// from before phrasing it.
final homeWidgetSummaryProvider = Provider.family<HomeWidgetSummary, int>((
  ref,
  appWidgetId,
) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final pinned =
      ref.watch(widgetInstanceCountersProvider(appWidgetId)).asData?.value ??
      const [];
  final registry = ref.watch(agentRegistryProvider);

  return HomeWidgetSummaryBuilder(registry: registry).build(
    snapshots: [for (final stored in snapshots) stored.snapshot],
    pinned: pinned,
  );
});

/// Counters the agent pinned that started or stopped moving (#149).
///
/// Empty is the ordinary answer and must stay cheap to render: most months
/// nothing has changed, and the dashboard shows nothing rather than a heading
/// over an empty space.
final paceChangesProvider = Provider<List<CounterShift>>((ref) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final pinned = ref.watch(pinnedCountersProvider).asData?.value ?? const [];

  return const PaceChangeFinder().find(
    snapshots: [for (final stored in snapshots) stored.snapshot],
    pinned: pinned,
  );
});

/// Asks Play whether it is holding a newer version (#195).
final playUpdateServiceProvider = Provider<PlayUpdateService>(
  (ref) => const PlayUpdateService(),
);

/// Asks the system for the export file to read back (#191).
///
/// Behind a provider so a widget test can answer with a file of its own: the
/// real picker needs a platform channel, which no test has.
final exportFilePickerProvider = Provider<ExportFilePicker>(
  (ref) => const ExportFilePicker(),
);

/// Badges the recent pace puts within reach, soonest first (#148).
///
/// Empty rather than absent when nothing qualifies: "no honest estimate" is a
/// normal state of this list, not a failure to load.
final withinReachProvider = Provider<List<ReachableBadge>>((ref) {
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];
  final registry = ref.watch(agentRegistryProvider);

  return const WithinReachBuilder().build(
    snapshots: [for (final stored in snapshots) stored.snapshot],
    registry: registry,
  );
});

/// The two snapshots a "What changed" reading runs between, with the history
/// it was chosen from.
class SnapshotComparison {
  const SnapshotComparison({
    required this.earlier,
    required this.later,
    required this.history,
    required this.changes,
  });

  final StoredSnapshot earlier;
  final StoredSnapshot later;

  /// Every stored snapshot, oldest first: what either end can move to.
  final List<StoredSnapshot> history;

  final SnapshotChanges changes;

  /// Snapshots the start can move to: those recorded strictly before the end,
  /// most recent first. Strictly, so the interval never runs backwards or
  /// collapses to a single moment.
  List<StoredSnapshot> get startChoices => [
    for (final s in history.reversed)
      if (s.snapshot.recordedAt.isBefore(later.snapshot.recordedAt)) s,
  ];

  /// Snapshots the end can move to: those recorded strictly after the start,
  /// most recent first.
  List<StoredSnapshot> get endChoices => [
    for (final s in history.reversed)
      if (s.snapshot.recordedAt.isAfter(earlier.snapshot.recordedAt)) s,
  ];
}

/// Which two snapshots to read between: [to] is the end, [from] the start.
///
/// A null [from] means the snapshot recorded just before [to], which is what
/// tapping a row in the list asks for.
typedef SnapshotInterval = ({String to, String? from});

/// What changed between two snapshots.
///
/// Null when there is no start to read from: [SnapshotInterval.to] names the
/// earliest snapshot and no start was chosen, or names no snapshot at all.
/// A chosen start that no longer exists, or that is not strictly earlier than
/// the end, falls back to the snapshot just before the end rather than
/// reading the interval backwards.
///
/// Ordered here rather than trusting the repository's order: "the one before"
/// is a fact about `recordedAt` and not about the order rows came back in.
final snapshotChangesProvider =
    Provider.family<SnapshotComparison?, SnapshotInterval>((ref, interval) {
      final stored = ref.watch(snapshotsProvider).asData?.value ?? const [];
      final registry = ref.watch(counterRegistryProvider).asData?.value;

      final sorted = [
        ...stored,
      ]..sort((a, b) => a.snapshot.recordedAt.compareTo(b.snapshot.recordedAt));
      final toIndex = sorted.indexWhere((s) => s.id == interval.to);
      if (toIndex < 0) return null;
      final later = sorted[toIndex];

      StoredSnapshot? earlier;
      if (interval.from != null) {
        for (final s in sorted) {
          if (s.id == interval.from &&
              s.snapshot.recordedAt.isBefore(later.snapshot.recordedAt)) {
            earlier = s;
          }
        }
      }
      if (earlier == null) {
        if (toIndex == 0) return null;
        earlier = sorted[toIndex - 1];
      }

      return SnapshotComparison(
        earlier: earlier,
        later: later,
        history: sorted,
        changes: SnapshotChangesBuilder(
          registry: registry,
        ).between(earlier: earlier.snapshot, later: later.snapshot),
      );
    });

/// Counter state derived from the whole history (§3.1.2, §3.2).
///
/// Recomputed from the snapshots rather than stored, so it stays correct when
/// a snapshot is edited or deleted.
final trackedCountersProvider = Provider<AsyncValue<List<TrackedCounter>>>(
  (ref) => ref
      .watch(snapshotsProvider)
      .whenData(
        (stored) =>
            const CounterTracker().track([for (final s in stored) s.snapshot]),
      ),
);

/// What the counter list is currently filtered and sorted by (§3.4).
class CounterQueryNotifier extends Notifier<CounterQuery> {
  @override
  CounterQuery build() => const CounterQuery();

  void search(String value) => state = state.copyWith(search: value);

  void sortBy(CounterSort sort) => state = state.copyWith(sort: sort);

  void showInactive(bool value) =>
      state = state.copyWith(includeInactive: value);

  void showMedalsOnly(bool value) => state = state.copyWith(medalsOnly: value);

  void showNeverMovedOnly(bool value) =>
      state = state.copyWith(neverMovedOnly: value);

  void measureOver(ProgressWindow window) =>
      state = state.copyWith(window: window);
}

final counterQueryProvider =
    NotifierProvider<CounterQueryNotifier, CounterQuery>(
      CounterQueryNotifier.new,
    );

/// Each counter's pace over the window the list is currently measuring (#89).
///
/// Derived from the whole history rather than from the tracked counters: a
/// window needs the value at a date, which a counter's last two values cannot
/// give.
final counterPaceProvider = Provider<Map<String, CounterPace>>((ref) {
  final window = ref.watch(counterQueryProvider).window;
  final snapshots = ref.watch(snapshotsProvider).asData?.value ?? const [];

  return paceByCounter([for (final s in snapshots) s.snapshot], window);
});

final pinnedCounterRepositoryProvider = Provider<PinnedCounterRepository>(
  (ref) => DriftPinnedCounterRepository(ref.watch(databaseProvider)),
);

/// Counters shown on the dashboard, falling back to the defaults until the
/// agent has picked their own (§3.3).
final pinnedCountersProvider = StreamProvider<List<String>>(
  (ref) => ref
      .watch(pinnedCounterRepositoryProvider)
      .watchPinned()
      .map(
        (pinned) => pinned.isEmpty ? PinnedCounterRepository.defaults : pinned,
      ),
);

final widgetInstanceCounterRepositoryProvider =
    Provider<WidgetInstanceCounterRepository>(
      (ref) =>
          DriftWidgetInstanceCounterRepository(ref.watch(databaseProvider)),
    );

/// One widget instance's own counter selection (#181), empty until it has
/// been configured. Family-keyed by `appWidgetId` since each instance is
/// independent.
final widgetInstanceCountersProvider = StreamProvider.family<List<String>, int>(
  (ref, appWidgetId) => ref
      .watch(widgetInstanceCounterRepositoryProvider)
      .watchPinnedFor(appWidgetId),
);

/// The dashboard cards, rebuilt whenever the history or the selection changes.
final dashboardProvider = Provider<AsyncValue<List<DashboardCard>>>((ref) {
  final snapshots = ref.watch(snapshotsProvider);
  final pinned = ref.watch(pinnedCountersProvider);

  if (snapshots.isLoading || pinned.isLoading) {
    return const AsyncValue.loading();
  }

  return snapshots.whenData(
    (stored) => const DashboardBuilder().build(
      snapshots: [for (final s in stored) s.snapshot],
      pinned: pinned.asData?.value ?? const [],
    ),
  );
});

final goalRepositoryProvider = Provider<GoalRepository>(
  (ref) => DriftGoalRepository(ref.watch(databaseProvider)),
);

/// Personal targets (§3.7), refreshed as they are set and removed.
final goalsProvider = StreamProvider<List<Goal>>(
  (ref) => ref.watch(goalRepositoryProvider).watchAll(),
);

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => PluginNotificationService(),
);

/// Phrases and posts the notifications of §3.7.
final notificationCoordinatorProvider = Provider<NotificationCoordinator>(
  (ref) => NotificationCoordinator(
    service: ref.watch(notificationServiceProvider),
    settings: ref.watch(settingsRepositoryProvider),
  ),
);

/// Whether reminders and milestone alerts may be posted (§3.7). Absent means
/// off: Android 13 grants the permission to nobody by default, so anything
/// else would be a switch that claims more than the system allows.
final notificationsEnabledProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.notifications)
      .map((value) => value == 'true'),
);

/// Days without a snapshot before the reminder fires.
final reminderDaysProvider = StreamProvider<int>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.reminderDays)
      .map((value) => int.tryParse(value ?? '') ?? 7),
);

/// Period the shareable card covers (§3.8). Kept out of the screen so the
/// choice survives a rebuild, and so a test can set it without tapping.
class ShareCardPeriodNotifier extends Notifier<SharePeriod> {
  @override
  SharePeriod build() => SharePeriod.month;

  void set(SharePeriod period) => state = period;
}

final shareCardPeriodProvider =
    NotifierProvider<ShareCardPeriodNotifier, SharePeriod>(
      ShareCardPeriodNotifier.new,
    );

/// The card itself, rebuilt when the history, the pinned selection or the
/// chosen period changes. Null inside the data means there is nothing to show.
final shareCardProvider = Provider<AsyncValue<ShareCardData?>>((ref) {
  final snapshots = ref.watch(snapshotsProvider);
  final pinned = ref.watch(pinnedCountersProvider);

  if (snapshots.isLoading || pinned.isLoading) {
    return const AsyncValue.loading();
  }

  return snapshots.whenData(
    (stored) => const ShareCardBuilder().build(
      snapshots: [for (final s in stored) s.snapshot],
      pinned: pinned.asData?.value ?? const [],
      period: ref.watch(shareCardPeriodProvider),
    ),
  );
});

/// How the app follows or overrides the system theme (§3.9).
final themeModeProvider = StreamProvider<ThemeMode>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.themeMode)
      .map(
        (value) => switch (value) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
      ),
);

/// Language the agent chose, or null to follow the system (§3.10).
///
/// Null is the default and the interesting case: the app has two translations
/// and should use whichever the phone asks for, rather than imposing one.
final localeProvider = StreamProvider<Locale?>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.locale)
      .map((value) => value == null || value.isEmpty ? null : Locale(value)),
);

/// Whether the app is tinted with the agent's faction colour (§3.9).
final factionColoursProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(settingsRepositoryProvider)
      .watch(SettingKeys.factionColours)
      .map((value) => value == 'true'),
);

/// The faction the newest snapshot reported, or null before any import.
///
/// Read from the history rather than stored as a preference: an agent who
/// changed faction re-imports, and the app should follow rather than keep
/// painting the old one.
final currentFactionProvider = Provider<String?>(
  (ref) =>
      ref.watch(snapshotsProvider).asData?.value.firstOrNull?.snapshot.faction,
);

/// Colour the whole app is generated from (§3.9).
///
/// Teal is the app's own; the faction colour only takes over when the agent
/// asked for it and a snapshot says which faction they are.
final themeSeedProvider = Provider<Color>((ref) {
  final wanted = ref.watch(factionColoursProvider).asData?.value ?? false;
  if (!wanted) return Colors.teal;

  final faction = ref.watch(currentFactionProvider);
  return (faction == null ? null : factionColour(faction)) ?? Colors.teal;
});

/// Which build is running, for a bug report that can be acted on.
final buildInfoProvider = FutureProvider<BuildInfo>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return BuildInfo(
    version: info.version,
    build: info.buildNumber,
    commit: BuildInfo.commitFromEnvironment,
  );
});

final changelogServiceProvider = Provider<ChangelogService>(
  (ref) => ChangelogService(settings: ref.watch(settingsRepositoryProvider)),
);

/// Release notes introduced since this device last recorded a seen build
/// (§9). Records nothing while there are notes to show: the dashboard calls
/// [changelogSeenProvider] once they have been dismissed.
final changelogCheckProvider = FutureProvider<List<ChangelogRelease>>((
  ref,
) async {
  final versionCode = await _installedVersionCode(ref);
  if (versionCode == null) return const [];

  return ref.watch(changelogServiceProvider).checkForUpdate(versionCode);
});

/// Records the running build's notes as seen, once they have been read.
final changelogSeenProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    final versionCode = await _installedVersionCode(ref);
    if (versionCode == null) return;

    await ref.read(changelogServiceProvider).markSeen(versionCode);
  },
);

Future<int?> _installedVersionCode(Ref ref) async {
  final build = await ref.read(buildInfoProvider.future);
  return int.tryParse(build.build);
}
