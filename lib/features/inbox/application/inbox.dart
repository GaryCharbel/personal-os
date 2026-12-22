import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../data/db/app_database.dart';
import '../../../domain/models/parsed_capture.dart';

/// The Inbox kind a capture read as [kind] is kept as.
InboxKind inboxKindFor(CaptureKind kind) => switch (kind) {
  CaptureKind.task => InboxKind.task,
  CaptureKind.reminder => InboxKind.reminder,
  CaptureKind.event => InboxKind.event,
  CaptureKind.note => InboxKind.note,
};

/// The side [c]'s text names with a tag (#work, #personal, #home, #life),
/// or null when it names none (a side only guessed from its words or the
/// default doesn't count: kept text isn't interpreted).
LifeEnvironment? taggedSide(ParsedCapture c) {
  final env = c.environment;
  return env != null && c.recognised.contains(env.label) ? env : null;
}

/// What's waiting in the Inbox, newest first, in the current Work/Personal
/// view (items kept without a side show in both).
final inboxItemsProvider = StreamProvider.autoDispose<List<InboxItem>>(
  (ref) => ref
      .watch(inboxRepositoryProvider)
      .watchOpen(env: ref.watch(environmentFilterProvider).environment),
);

/// How many items the Inbox page lists in the current view (the sidebar's
/// badge), so the two always agree.
final inboxCountProvider = StreamProvider<int>(
  (ref) => ref
      .watch(inboxRepositoryProvider)
      .watchOpenCount(env: ref.watch(environmentFilterProvider).environment),
);
