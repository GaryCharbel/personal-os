import '../../../data/db/app_database.dart';

/// What the note editor is editing: a note being written or changed. Pure,
/// so its rules are tested without a screen.
class NoteDraft {
  const NoteDraft({required this.environment, this.title = '', this.body = ''});

  /// A new note on [environment]'s side.
  const NoteDraft.fresh(LifeEnvironment environment)
    : this(environment: environment);

  /// [n] as it is now.
  factory NoteDraft.of(Note n) =>
      NoteDraft(environment: n.environment, title: n.title, body: n.body);

  /// The longest title a note takes.
  static const maxTitle = 200;

  /// The longest text a note takes (about fifty pages).
  static const maxBody = 100000;

  final LifeEnvironment environment;
  final String title;
  final String body;

  NoteDraft copyWith({
    LifeEnvironment? environment,
    String? title,
    String? body,
  }) => NoteDraft(
    environment: environment ?? this.environment,
    title: title ?? this.title,
    body: body ?? this.body,
  );

  /// Whether nothing has been written.
  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty;

  /// Whether this says the same as [other] (so there's nothing to lose).
  bool sameAs(NoteDraft other) =>
      environment == other.environment &&
      title.trim() == other.title.trim() &&
      body == other.body;

  /// Why this can't be saved (said to the user as is), or null when it can.
  String? get problem {
    if (isEmpty) return 'Write something first: a title or some text.';
    final t = title.trim();
    if (t.length > maxTitle) {
      return 'That title is too long (${t.length} characters). Keep it '
          'under $maxTitle, and put the rest in the text.';
    }
    if (body.length > maxBody) {
      return 'That note is too long (${body.length} characters). Keep it '
          'under $maxBody: split it into two notes.';
    }
    return null;
  }
}
