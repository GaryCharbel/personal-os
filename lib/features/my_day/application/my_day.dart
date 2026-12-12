import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/utils/dates.dart';
import '../../../data/db/app_database.dart';

/// Today's My Day list in the current environment view. Follows the clock:
/// at midnight it becomes the new (empty) day's list.
final myDayTasksProvider = StreamProvider<List<Task>>((ref) {
  final day = dayKey(ref.watch(todayProvider));
  final env = ref.watch(environmentFilterProvider).environment;
  return ref
      .watch(taskRepositoryProvider)
      .watchMyDay(day)
      .map(
        (list) => env == null
            ? list
            : list.where((t) => t.environment == env).toList(),
      );
});
