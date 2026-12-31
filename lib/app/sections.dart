import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/analytics/presentation/analytics_screen.dart';
import '../features/archive/presentation/archive_screen.dart';
import '../features/assistant/presentation/jarvis_screen.dart';
import '../features/calendar/presentation/calendar_screen.dart';
import '../features/finance/presentation/finance_screen.dart';
import '../features/focus/presentation/focus_screen.dart';
import '../features/habits/presentation/habit_details_screen.dart';
import '../features/habits/presentation/habits_screen.dart';
import '../features/inbox/application/inbox.dart';
import '../features/inbox/presentation/inbox_screen.dart';
import '../features/my_day/presentation/my_day_screen.dart';
import '../features/notes/presentation/notes_screen.dart';
import '../features/overview/presentation/overview_screen.dart';
import '../features/projects/presentation/project_screen.dart';
import '../features/projects/presentation/projects_screen.dart';
import '../features/reminders/presentation/reminders_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/tasks/presentation/tasks_screen.dart';

/// A top-level destination in the sidebar. Modules are added here only once
/// they are complete; the sidebar and router are generated from this list.
class AppSection {
  const AppSection({
    required this.id,
    required this.label,
    required this.icon,
    required this.path,
    required this.builder,
    this.group = SectionGroup.main,
    this.usesEnvironment = false,
    this.routes = const [],
    this.badge,
    this.keywords = const [],
    this.shortcut,
    this.shortcutLabel,
  }) : assert((shortcut == null) == (shortcutLabel == null));

  final String id;
  final String label;
  final IconData icon;
  final String path;
  final Widget Function(BuildContext context, GoRouterState state) builder;
  final SectionGroup group;

  /// Shows the ALL | WORK | PERSONAL toggle in the top bar.
  final bool usesEnvironment;

  /// Nested routes (e.g. /projects/:id).
  final List<RouteBase> routes;

  /// A count shown next to it in the sidebar (hidden at 0).
  final ProviderListenable<AsyncValue<int>>? badge;

  /// Other words that find this page in the command palette (Ctrl+K).
  final List<String> keywords;

  /// A key of its own that opens it from anywhere, for a page outside
  /// Ctrl+1 to Ctrl+9, with [shortcutLabel] as the sidebar, the palette
  /// and Settings › Shortcuts write it ('Ctrl + J').
  final ShortcutActivator? shortcut;
  final String? shortcutLabel;
}

enum SectionGroup { main, spaces, system }

final List<AppSection> appSections = [
  AppSection(
    id: 'overview',
    label: 'Overview',
    icon: Icons.space_dashboard_rounded,
    path: '/overview',
    keywords: ['home', 'dashboard', 'start'],
    usesEnvironment: true,
    builder: (context, state) => const OverviewScreen(),
  ),
  AppSection(
    id: 'my-day',
    label: 'My Day',
    icon: Icons.wb_sunny_rounded,
    path: '/my-day',
    keywords: ['today', 'plan'],
    usesEnvironment: true,
    builder: (context, state) => const MyDayScreen(),
  ),
  AppSection(
    id: 'tasks',
    label: 'Tasks',
    icon: Icons.task_alt_rounded,
    path: '/tasks',
    keywords: ['to-do', 'todo', 'list'],
    usesEnvironment: true,
    builder: (context, state) => const TasksScreen(),
  ),
  AppSection(
    id: 'calendar',
    label: 'Calendar',
    icon: Icons.calendar_month_rounded,
    path: '/calendar',
    keywords: ['events', 'schedule', 'agenda'],
    usesEnvironment: true,
    builder: (context, state) => const CalendarScreen(),
  ),
  AppSection(
    id: 'reminders',
    label: 'Reminders',
    icon: Icons.notifications_rounded,
    path: '/reminders',
    keywords: ['alerts', 'notifications', 'alarm'],
    usesEnvironment: true,
    builder: (context, state) => const RemindersScreen(),
  ),
  AppSection(
    id: 'projects',
    label: 'Projects',
    icon: Icons.folder_special_rounded,
    path: '/projects',
    keywords: ['clients', 'work'],
    usesEnvironment: true,
    // One project's dashboard is the same page with `?id=`: a nested route
    // would paint the list underneath it.
    builder: (context, state) => switch (state.uri.queryParameters['id']) {
      final id? => ProjectScreen(key: ValueKey(id), projectId: id),
      null => const ProjectsScreen(),
    },
  ),
  AppSection(
    id: 'notes',
    label: 'Notes',
    icon: Icons.sticky_note_2_rounded,
    path: '/notes',
    keywords: ['notebook', 'memo', 'write'],
    usesEnvironment: true,
    // One note opens to read with `?id=` (the palette's links).
    builder: (context, state) =>
        NotesScreen(openNoteId: state.uri.queryParameters['id']),
  ),
  AppSection(
    id: 'habits',
    label: 'Habits',
    icon: Icons.repeat_rounded,
    path: '/habits',
    keywords: ['routine', 'streak', 'daily'],
    usesEnvironment: true,
    // One habit's history is the same page with `?id=`, like a project.
    builder: (context, state) => switch (state.uri.queryParameters['id']) {
      final id? => HabitDetailsScreen(key: ValueKey(id), habitId: id),
      null => const HabitsScreen(),
    },
  ),
  AppSection(
    id: 'analytics',
    label: 'Analytics',
    icon: Icons.insights_rounded,
    path: '/analytics',
    keywords: ['stats', 'charts', 'reports'],
    usesEnvironment: true,
    builder: (context, state) => const AnalyticsScreen(),
  ),
  AppSection(
    id: 'inbox',
    label: 'Inbox',
    icon: Icons.inbox_rounded,
    path: '/inbox',
    keywords: ['capture', 'unsorted', 'later'],
    usesEnvironment: true,
    badge: inboxCountProvider,
    builder: (context, state) => const InboxScreen(),
  ),
  AppSection(
    id: 'finance',
    label: 'Finance',
    icon: Icons.account_balance_wallet_rounded,
    path: '/finance',
    keywords: ['money', 'expenses', 'income', 'budget'],
    usesEnvironment: true,
    builder: (context, state) => const FinanceScreen(),
  ),
  AppSection(
    id: 'focus',
    label: 'Focus',
    icon: Icons.center_focus_strong_rounded,
    path: '/focus',
    keywords: ['timer', 'pomodoro', 'session', 'concentrate'],
    usesEnvironment: true,
    builder: (context, state) => const FocusScreen(),
  ),
  AppSection(
    id: 'jarvis',
    label: 'JARVIS',
    icon: Icons.auto_awesome_rounded,
    path: '/jarvis',
    keywords: ['assistant', 'ai', 'chat', 'claude', 'ask'],
    shortcut: const SingleActivator(LogicalKeyboardKey.keyJ, control: true),
    shortcutLabel: 'Ctrl + J',
    builder: (context, state) => const JarvisScreen(),
  ),
  AppSection(
    id: 'archive',
    label: 'Archive',
    icon: Icons.inventory_2_rounded,
    path: '/archive',
    keywords: ['deleted', 'trash', 'restore'],
    usesEnvironment: true,
    builder: (context, state) => const ArchiveScreen(),
  ),
  AppSection(
    id: 'settings',
    label: 'Settings',
    icon: Icons.tune_rounded,
    path: '/settings',
    keywords: ['preferences', 'options', 'shortcuts', 'backup'],
    group: SectionGroup.system,
    builder: (context, state) =>
        SettingsScreen(initialTab: state.uri.queryParameters['tab']),
  ),
];

/// Where the app opens.
String get initialLocation => appSections.first.path;
