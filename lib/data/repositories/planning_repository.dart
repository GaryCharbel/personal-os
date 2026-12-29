import 'package:drift/drift.dart';

import '../../core/utils/text.dart';
import '../db/app_database.dart';

/// Typed planning text that can't be saved as it is (too long, or a rating
/// outside 1 to 5). [message] says what to change.
class PlanningInputException implements Exception {
  const PlanningInputException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The day's plan (morning intention) and review (wins, blockers, rating):
/// one row per local day, keyed by its `yyyy-MM-dd` text. The table has no
/// Work/Personal column, so a day's plan and review cover both sides.
class PlanningRepository {
  PlanningRepository(this._db);
  final AppDatabase _db;

  /// The longest intention in visible characters (an emoji counts once),
  /// after trimming: one line, not an essay.
  static const maxIntention = 200;

  /// The longest wins or blockers text, after trimming.
  static const maxNote = 2000;

  $DailyReviewsTable get _t => _db.dailyReviews;

  /// [text] on one line: line breaks (pasted, say) become single spaces,
  /// and it is trimmed. The intention is shown as one line.
  static String oneLine(String text) =>
      text.replaceAll(RegExp(r'[ \t]*[\r\n]+[ \t]*'), ' ').trim();

  /// Why [intention] can't be saved (too long), or null when it can.
  static String? intentionProblem(String intention) {
    final n = visibleLength(oneLine(intention));
    if (n <= maxIntention) return null;
    return 'The intention is $n characters; the limit is $maxIntention. '
        'Keep it to one line and put the details in a note.';
  }

  /// Why the [label] text (Wins, Blockers) can't be saved, or null.
  static String? noteProblem(String label, String text) {
    final n = visibleLength(text.trim());
    if (n <= maxNote) return null;
    return '$label is $n characters; the limit is $maxNote. Shorten it, or '
        'keep the longer version in a note.';
  }

  /// Why [rating] can't be saved (outside 1 to 5), or null.
  static String? ratingProblem(int? rating) =>
      rating == null || (rating >= 1 && rating <= 5)
      ? null
      : 'The rating is $rating; pick 1 to 5, or none.';

  /// [day]'s row, or null when nothing has been planned or reviewed.
  Future<DailyReview?> getDay(String day) =>
      (_db.select(_t)..where((r) => r.day.equals(day))).getSingleOrNull();

  /// [day]'s row as it changes; null while nothing is saved for it.
  Stream<DailyReview?> watchDay(String day) =>
      (_db.select(_t)..where((r) => r.day.equals(day))).watchSingleOrNull();

  /// Saves [day]'s intention (trimmed), creating the day if needed. The
  /// first plan's time is kept when the plan is edited; the review is left
  /// as it is. Throws [PlanningInputException] when the text is too long
  /// (nothing is saved).
  Future<void> savePlan(String day, {required String intention}) async {
    if (intentionProblem(intention) case final p?) {
      throw PlanningInputException(p);
    }
    final clean = oneLine(intention);
    return _db.transaction(() async {
      final now = DateTime.now();
      final existing = await getDay(day);
      if (existing == null) {
        await _db
            .into(_t)
            .insert(
              DailyReviewsCompanion.insert(
                day: day,
                intention: Value(clean),
                plannedAt: Value(now),
              ),
            );
        return;
      }
      await (_db.update(_t)..where((r) => r.id.equals(existing.id))).write(
        DailyReviewsCompanion(
          intention: Value(clean),
          plannedAt: Value(existing.plannedAt ?? now),
          updatedAt: Value(now),
        ),
      );
    });
  }

  /// Saves [day]'s review (texts trimmed, [rating] 1 to 5 or none) and
  /// marks it reviewed now, creating the day if needed; the plan is left as
  /// it is. Throws [PlanningInputException] when something can't be saved
  /// (nothing is saved).
  Future<void> saveReview(
    String day, {
    required String wins,
    required String blockers,
    int? rating,
  }) async {
    final problem =
        noteProblem('Wins', wins) ??
        noteProblem('Blockers', blockers) ??
        ratingProblem(rating);
    if (problem != null) throw PlanningInputException(problem);
    final review = DailyReviewsCompanion(
      wins: Value(wins.trim()),
      blockers: Value(blockers.trim()),
      rating: Value(rating),
    );
    return _db.transaction(() async {
      final now = DateTime.now();
      final existing = await getDay(day);
      if (existing == null) {
        await _db
            .into(_t)
            .insert(review.copyWith(day: Value(day), reviewedAt: Value(now)));
        return;
      }
      await (_db.update(_t)..where((r) => r.id.equals(existing.id))).write(
        review.copyWith(reviewedAt: Value(now), updatedAt: Value(now)),
      );
    });
  }
}
