import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/dates.dart';
import '../data/backup/backup_service.dart';
import '../data/db/app_database.dart';
import '../data/repositories/activity_repository.dart';
import '../data/repositories/ai_usage_repository.dart';
import '../data/repositories/archive_purge_repository.dart';
import '../data/repositories/assistant_repository.dart';
import '../data/repositories/attachment_repository.dart';
import '../data/repositories/event_repository.dart';
import '../data/repositories/finance_repository.dart';
import '../data/repositories/focus_repository.dart';
import '../data/repositories/habit_repository.dart';
import '../data/repositories/inbox_repository.dart';
import '../data/repositories/inbox_results.dart';
import '../data/repositories/note_repository.dart';
import '../data/repositories/planning_repository.dart';
import '../data/repositories/project_repository.dart';
import '../data/repositories/recurring_repository.dart';
import '../data/repositories/reminder_repository.dart';
import '../data/repositories/search_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/tag_repository.dart';
import '../data/repositories/task_reminder_sync.dart';
import '../data/repositories/task_repository.dart';
import '../domain/models/app_settings.dart';
import '../features/tasks/presentation/widgets/day_tasks_card.dart';
import '../services/ai/spend_ledger.dart';
import '../services/bootstrap_config.dart';
import '../services/desktop/autostart_service.dart';
import '../services/desktop/hotkey_service.dart';
import '../services/desktop/window_service.dart';
import '../services/logger.dart';
import '../services/notification_service.dart';
import '../services/reminder_scheduler.dart';

// ======================================================== infrastructure

/// Overridden in main() with the opened database (and in tests with an
/// in-memory one).
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('databaseProvider must be overridden'),
);

/// Root folder for app data (attachments, backups). Overridable in tests.
final appDataDirProvider = Provider<Future<Directory> Function()>(
  (ref) => getApplicationSupportDirectory,
);

final activityRepositoryProvider = Provider(
  (ref) => ActivityRepository(ref.watch(databaseProvider)),
);
final taskRepositoryProvider = Provider(
  (ref) => TaskRepository(
    ref.watch(databaseProvider),
    ref.watch(activityRepositoryProvider),
    // Task reminders move with their task and repeat with it.
    reminders: TaskReminderSync(
      ref.watch(databaseProvider),
      ref.watch(reminderRepositoryProvider),
    ),
    attachments: ref.watch(attachmentRepositoryProvider),
  ),
);
final projectRepositoryProvider = Provider(
  (ref) => ProjectRepository(
    ref.watch(databaseProvider),
    ref.watch(activityRepositoryProvider),
  ),
);
final eventRepositoryProvider = Provider(
  (ref) => EventRepository(
    ref.watch(databaseProvider),
    ref.watch(activityRepositoryProvider),
    // An event's reminder moves, repeats and goes with it.
    reminders: ref.watch(reminderRepositoryProvider),
  ),
);
final reminderRepositoryProvider = Provider(
  (ref) => ReminderRepository(
    ref.watch(databaseProvider),
    ref.watch(activityRepositoryProvider),
  ),
);
final noteRepositoryProvider = Provider(
  (ref) => NoteRepository(
    ref.watch(databaseProvider),
    ref.watch(activityRepositoryProvider),
  ),
);
final financeRepositoryProvider = Provider(
  (ref) => FinanceRepository(ref.watch(databaseProvider)),
);
final recurringRepositoryProvider = Provider(
  (ref) => RecurringRepository(ref.watch(databaseProvider)),
);
final inboxRepositoryProvider = Provider(
  (ref) => InboxRepository(ref.watch(databaseProvider)),
);

/// What Inbox items became, for undoing it.
final inboxResultsProvider = Provider(
  (ref) => InboxResults(
    ref.watch(databaseProvider),
    tasks: ref.watch(taskRepositoryProvider),
    notes: ref.watch(noteRepositoryProvider),
    reminders: ref.watch(reminderRepositoryProvider),
    events: ref.watch(eventRepositoryProvider),
    archive: ref.watch(archivePurgeRepositoryProvider),
  ),
);
final habitRepositoryProvider = Provider(
  (ref) => HabitRepository(ref.watch(databaseProvider)),
);
final planningRepositoryProvider = Provider(
  (ref) => PlanningRepository(ref.watch(databaseProvider)),
);

/// Finds tasks, projects, notes and habits by name (the command palette).
final searchRepositoryProvider = Provider(
  (ref) => SearchRepository(ref.watch(databaseProvider)),
);

final tagRepositoryProvider = Provider(
  (ref) => TagRepository(ref.watch(databaseProvider)),
);

/// The clock focus sessions run on: "now" for starting, pausing and
/// stopping, and for the timer on screen. Overridden in tests.
final focusClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
final focusRepositoryProvider = Provider(
  (ref) => FocusRepository(
    ref.watch(databaseProvider),
    clock: ref.watch(focusClockProvider),
  ),
);
final assistantRepositoryProvider = Provider(
  (ref) => AssistantRepository(ref.watch(databaseProvider)),
);

/// This month's AI spend kept outside the database (`ai_spend.json`
/// beside `bootstrap.json`), so restoring a backup never lowers it.
/// Overridden in main() with the one loaded from disk; tests get one that
/// keeps it in memory.
final spendLedgerProvider = Provider<SpendLedger>(
  (ref) => SpendLedger.memory(),
);

/// What AI requests have cost (Settings › AI and the spend guard). Its
/// month figure is the higher of the database and [spendLedgerProvider].
final aiUsageRepositoryProvider = Provider(
  (ref) => AiUsageRepository(
    ref.watch(databaseProvider),
    highWater: ref.watch(spendLedgerProvider),
  ),
);
final settingsRepositoryProvider = Provider(
  (ref) => SettingsRepository(ref.watch(databaseProvider)),
);
final attachmentRepositoryProvider = Provider((ref) {
  final root = ref.watch(appDataDirProvider);
  return AttachmentRepository(
    ref.watch(databaseProvider),
    () async => Directory(p.join((await root()).path, 'attachments')),
  );
});

/// Delete forever, from the Archive.
final archivePurgeRepositoryProvider = Provider(
  (ref) => ArchivePurgeRepository(
    ref.watch(databaseProvider),
    ref.watch(attachmentRepositoryProvider),
    reminders: ref.watch(reminderRepositoryProvider),
  ),
);
final backupServiceProvider = Provider((ref) {
  final root = ref.watch(appDataDirProvider);
  // The month's AI spend figure noted just before a restore, and the
  // moment it was noted: right after the restore the figure is set back to
  // it, so the restore neither lowers it nor counts returning rows twice.
  // If noting or setting fails the restore still goes ahead: the figure
  // never goes down within a month either way.
  ({DateTime at, int micros})? figureBefore;
  return BackupService(
    ref.watch(databaseProvider),
    backupDir: () async => Directory(p.join((await root()).path, 'backups')),
    beforeReplace: () async {
      figureBefore = null;
      try {
        final now = ref.read(nowProvider);
        final micros = await ref
            .read(aiUsageRepositoryProvider)
            .figureBeforeRestore(now);
        figureBefore = (at: now, micros: micros);
      } on Object catch (e, st) {
        log.error('ai spend not noted before a restore', e, st);
      }
    },
    afterReplace: () async {
      final before = figureBefore;
      figureBefore = null;
      if (before == null) return;
      try {
        await ref
            .read(aiUsageRepositoryProvider)
            .keepFigureAfterRestore(before.at, before.micros);
      } on Object catch (e, st) {
        log.error('ai spend not kept after a restore', e, st);
      }
    },
  );
});

// ============================================================== settings

/// Settings loaded before runApp; overridden in main() with the stored value.
final initialSettingsProvider = Provider<AppSettings>(
  (ref) => const AppSettings(),
);

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  /// Applies a change and persists it. The UI updates immediately; a failed
  /// write is reported by the returned future.
  Future<void> update(AppSettings Function(AppSettings s) change) async {
    state = change(state);
    final saving = state;
    await ref.read(settingsRepositoryProvider).save(saving);
    if (ref.mounted) ref.read(storedSettingsProvider.notifier)._wrote(saving);
  }

  /// Puts [settings] in force without writing them: for a value kept after
  /// its write failed. The next [update] that succeeds writes them along.
  void setUnsaved(AppSettings settings) => state = settings;
}

final settingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

/// The settings last known to be in the store: the ones loaded at startup,
/// then whatever each successful [SettingsController.update] wrote. It
/// differs from [settingsProvider] while a write is on its way, or when a
/// value was kept after its write failed ([SettingsController.setUnsaved]).
class StoredSettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.read(initialSettingsProvider);

  void _wrote(AppSettings settings) => state = settings;
}

final storedSettingsProvider =
    NotifierProvider<StoredSettingsController, AppSettings>(
      StoredSettingsController.new,
    );

final dateFormatsProvider = Provider<DateFormats>((ref) {
  final s = ref.watch(settingsProvider);
  return DateFormats(use24h: s.use24h, dayFirst: s.dayFirst);
});

// ===================================================== environment toggle

/// The global ALL | WORK | PERSONAL filter (initialised from settings).
class EnvironmentFilterController extends Notifier<EnvironmentFilter> {
  @override
  EnvironmentFilter build() => ref.read(settingsProvider).defaultEnvironment;

  void set(EnvironmentFilter value) => state = value;
}

final environmentFilterProvider =
    NotifierProvider<EnvironmentFilterController, EnvironmentFilter>(
      EnvironmentFilterController.new,
    );

// ================================================================= clock

/// "Now", refreshed every minute so greetings, overdue badges and the
/// current-time line stay correct without per-widget timers.
final clockProvider = StreamProvider<DateTime>((ref) async* {
  yield DateTime.now();
  final controller = StreamController<DateTime>();
  Timer? timer;
  void schedule() {
    final now = DateTime.now();
    final next = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    timer = Timer(next.difference(now), () {
      controller.add(DateTime.now());
      schedule();
    });
  }

  schedule();
  ref.onDispose(() {
    timer?.cancel();
    controller.close();
  });
  yield* controller.stream;
});

/// Synchronous "now" for widgets: the clock value or DateTime.now().
final nowProvider = Provider<DateTime>(
  (ref) => ref.watch(clockProvider).value ?? DateTime.now(),
);

/// Today's local date, changes at midnight.
final todayProvider = Provider<DateTime>((ref) {
  final now = ref.watch(nowProvider);
  return DateTime(now.year, now.month, now.day);
});

// ================================================================= shell

/// Day selected in the side panel's mini calendar, listed by its day card;
/// the Tasks calendar highlights and sets it too.
/// A selection on today moves to the new day at midnight; any other day
/// stays where the user put it.
class SelectedDayController extends Notifier<DateTime> {
  @override
  DateTime build() {
    // Listened, not watched: a rebuild would drop a day picked by hand.
    ref.listen(todayProvider, (was, today) {
      if (was != null && state.isSameDay(was)) state = today;
    });
    return ref.read(todayProvider);
  }

  void set(DateTime day) => state = DateTime(day.year, day.month, day.day);
}

final selectedDayProvider = NotifierProvider<SelectedDayController, DateTime>(
  SelectedDayController.new,
);

/// Cards modules contribute to the right panel (agenda, reminders...).
final rightPanelCardsProvider = Provider<List<WidgetBuilder>>(
  (ref) => [(_) => const DayTasksCard()],
);

/// What's due on one day, per environment, for the mini calendar's dots.
typedef DayLoad = ({int open, int done});

/// Days with tasks due in the six weeks starting [gridStart] (the calendar's
/// visible grid): local day key → environment → open / finished counts.
/// Matches the day card below the calendar (archived tasks excluded) and
/// follows the ALL | WORK | PERSONAL view. Disposed when the month changes.
final dayMarkersProvider = StreamProvider.autoDispose
    .family<Map<String, Map<LifeEnvironment, DayLoad>>, DateTime>((
      ref,
      gridStart,
    ) {
      final env = ref.watch(environmentFilterProvider).environment;
      return ref
          .watch(taskRepositoryProvider)
          .watch(
            TaskQuery(
              environment: env,
              dueFrom: gridStart,
              dueBefore: gridStart.addDays(42),
            ),
          )
          .map((tasks) {
            final days = <String, Map<LifeEnvironment, DayLoad>>{};
            for (final t in tasks) {
              final due = t.dueAt;
              if (due == null) continue;
              final perEnv = days.putIfAbsent(dayKey(due.toLocal()), () => {});
              final was = perEnv[t.environment] ?? (open: 0, done: 0);
              perEnv[t.environment] = t.status.isOpen
                  ? (open: was.open + 1, done: was.done)
                  : (open: was.open, done: was.done + 1);
            }
            return days;
          });
    });

/// When set (e.g. a selected task's details), replaces the panel content.
class RightPanelOverride extends Notifier<Widget?> {
  @override
  Widget? build() => null;

  /// Screens clear their override when they're disposed, which can be after
  /// the whole app (and this provider) has shut down: then there's nothing
  /// to update.
  void show(Widget? widget) {
    if (!ref.mounted) return;
    state = widget;
  }

  /// Clears the panel only if it still shows [widget]: a screen leaving
  /// must not wipe what the next screen just put there.
  void clearIf(Widget? widget) {
    if (!ref.mounted || widget == null || !identical(state, widget)) return;
    state = null;
  }
}

final rightPanelOverrideProvider =
    NotifierProvider<RightPanelOverride, Widget?>(RightPanelOverride.new);

/// On narrow windows the right panel overlays the workspace; this tracks
/// whether that overlay is open (the docked state is a saved setting).
class PanelOverlayController extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;
  void close() => state = false;
}

final panelOverlayProvider = NotifierProvider<PanelOverlayController, bool>(
  PanelOverlayController.new,
);

/// Width from which the right panel docks beside the workspace.
const panelDockMinWidth = 1280.0;

/// Toggles the right panel the right way for the current window width.
void toggleRightPanel(WidgetRef ref, double windowWidth) {
  if (windowWidth >= panelDockMinWidth) {
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(rightPanelOpen: !s.rightPanelOpen));
  } else {
    ref.read(panelOverlayProvider.notifier).toggle();
  }
}

// ============================================================= services

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NullNotificationService(),
);
final windowServiceProvider = Provider<WindowService?>((ref) => null);

/// The OS-wide quick capture shortcut; null where there is none (tests,
/// unsupported platforms). Overridden in main.
final globalHotkeysProvider = Provider<GlobalHotkeys?>((ref) => null);

/// Asks the shell to open quick capture (global shortcut, tray menu). Each
/// request bumps the count.
class QuickCaptureRequests extends Notifier<int> {
  @override
  int build() => 0;

  void request() => state++;

  /// From outside the window (global shortcut, tray): bring the window back
  /// first and let it draw a frame; a request made while it's minimised
  /// would otherwise be lost.
  Future<void> requestFromOutside() async {
    // Holding the shortcut repeats it (Windows key auto-repeat): one press
    // at a time.
    if (_outsideInFlight) return;
    _outsideInFlight = true;
    try {
      await ref.read(windowServiceProvider)?.showAndFocus(fromShortcut: true);
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(seconds: 1),
      );
    } on Object catch (e) {
      log.warn('bringing the window forward for quick capture', e);
    } finally {
      _outsideInFlight = false;
    }
    if (ref.mounted) request();
  }

  bool _outsideInFlight = false;
}

final quickCaptureRequestsProvider =
    NotifierProvider<QuickCaptureRequests, int>(QuickCaptureRequests.new);

/// Registers or releases the global shortcut as the setting changes, and
/// reports whether it works. Kept alive by the shell.
class GlobalHotkeyController extends Notifier<HotkeyStatus> {
  @override
  HotkeyStatus build() {
    final hotkeys = ref.watch(globalHotkeysProvider);
    final enabled = ref.watch(
      settingsProvider.select((s) => s.globalHotkeyEnabled),
    );
    if (hotkeys == null) return HotkeyStatus.off;
    ref.onDispose(hotkeys.disable);
    if (!enabled) return HotkeyStatus.off;
    hotkeys.enable(_pressed).then((status) {
      // The setting may have been switched off while registering.
      if (ref.mounted && ref.read(settingsProvider).globalHotkeyEnabled) {
        state = status;
      }
    });
    return HotkeyStatus.off;
  }

  /// Bring the app forward and open the box.
  void _pressed() =>
      ref.read(quickCaptureRequestsProvider.notifier).requestFromOutside();
}

final globalHotkeyProvider =
    NotifierProvider<GlobalHotkeyController, HotkeyStatus>(
      GlobalHotkeyController.new,
    );
final autostartServiceProvider = Provider<AutostartService>(
  (ref) => AutostartService(),
);
final bootstrapConfigProvider = Provider<BootstrapConfig>(
  (ref) => throw UnimplementedError(),
);

/// A notification's Open (or a click on it): bring the app forward on the
/// Reminders page, at that reminder. The shell goes to the page; the page
/// takes the reminder and opens what it's about.
class ReminderOpenRequests extends Notifier<int> {
  @override
  int build() => 0;

  ({String id, DateTime at})? _pending;

  /// How long a request waits to be taken. One nobody took (the page never
  /// came up) mustn't open something out of nowhere much later.
  static const keepFor = Duration(seconds: 15);

  /// The reminder waiting to be opened, handed over once.
  String? take({DateTime? now}) {
    final p = _pending;
    _pending = null;
    if (p == null) return null;
    return (now ?? DateTime.now()).difference(p.at) > keepFor ? null : p.id;
  }

  /// From a notification, so possibly while the window is hidden or
  /// minimised: bring it back and let it draw a frame first, or the
  /// request would be lost. [id] is the reminder's, or `info:reminders`
  /// for the summary of missed reminders (the page, nothing to open).
  /// Other informational notifications (the test one) open nothing.
  Future<void> requestFromOutside(String id) async {
    if (id.isEmpty || (id.startsWith('info:') && id != 'info:reminders')) {
      return;
    }
    try {
      await ref.read(windowServiceProvider)?.showAndFocus();
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(seconds: 1),
      );
    } on Object catch (e) {
      log.warn('bringing the window forward for a reminder', e);
    }
    if (!ref.mounted) return;
    _pending = (id: id, at: DateTime.now());
    state++;
  }
}

final reminderOpenRequestsProvider =
    NotifierProvider<ReminderOpenRequests, int>(ReminderOpenRequests.new);

/// The payload of the notification saying a focus block is done: a click
/// on it reports `info:focus`.
const focusNotificationPayload = 'focus';

/// A click on the "focus block done" notification: bring the app forward
/// on the Focus page (the shell goes there). Each request bumps the count.
class FocusOpenRequests extends Notifier<int> {
  @override
  int build() => 0;

  /// From a notification, so possibly while the window is hidden or
  /// minimised: bring it back and let it draw a frame first.
  Future<void> requestFromOutside() async {
    try {
      await ref.read(windowServiceProvider)?.showAndFocus();
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(seconds: 1),
      );
    } on Object catch (e) {
      log.warn('bringing the window forward for focus', e);
    }
    if (ref.mounted) state++;
  }
}

final focusOpenRequestsProvider = NotifierProvider<FocusOpenRequests, int>(
  FocusOpenRequests.new,
);

final reminderSchedulerProvider = Provider<ReminderScheduler>((ref) {
  final scheduler = ReminderScheduler(
    reminders: ref.watch(reminderRepositoryProvider),
    tasks: ref.watch(taskRepositoryProvider),
    notifications: ref.watch(notificationServiceProvider),
    onOpen: (id) => unawaited(
      id == 'info:$focusNotificationPayload'
          ? ref.read(focusOpenRequestsProvider.notifier).requestFromOutside()
          : ref
                .read(reminderOpenRequestsProvider.notifier)
                .requestFromOutside(id),
    ),
  );
  ref.onDispose(scheduler.stop);
  return scheduler;
});

/// Health summary for the sidebar status dot.
class AppStatus {
  const AppStatus({
    required this.healthy,
    required this.label,
    required this.detail,
  });
  final bool healthy;
  final String label;
  final String detail;
}

class AppStatusController extends Notifier<AppStatus> {
  @override
  AppStatus build() => const AppStatus(
    healthy: true,
    label: 'All systems local',
    detail: 'Database open · data stays on this computer',
  );

  void set(AppStatus status) => state = status;
}

final appStatusProvider = NotifierProvider<AppStatusController, AppStatus>(
  AppStatusController.new,
);
