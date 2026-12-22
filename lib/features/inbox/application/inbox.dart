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

/// What's waiting in the Inbox, newest first, in the current Work/Personal
/// view (items kept without a side show in both).
final inboxItemsProvider = StreamProvider.autoDispose<List<InboxItem>>(
  (ref) => ref
      .watch(inboxRepositoryProvider)
      .watchOpen(env: ref.watch(environmentFilterProvider).environment),
);

/// How many items are waiting, on both sides (the sidebar's badge).
final inboxCountProvider = StreamProvider<int>(
  (ref) => ref.watch(inboxRepositoryProvider).watchOpenCount(),
);
