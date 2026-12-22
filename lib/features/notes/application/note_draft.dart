import '../../../data/db/app_database.dart';
import '../../../data/repositories/note_repository.dart';

/// What the note editor is editing: a note being written or changed. Pure,
/// so its rules are tested without a screen.
class NoteDraft {
  const NoteDraft({
    required this.environment,
    this.title = '',
    this.body = '',
    this.tags = const [],
    this.projectId,
    this.taskId,
  });

  /// A new note on [environment]'s side.
  const NoteDraft.fresh(
    LifeEnvironment environment, {
    String? projectId,
    String? taskId,
  }) : this(environment: environment, projectId: projectId, taskId: taskId);

  /// [n] as it is now, with its [tags].
  factory NoteDraft.of(Note n, {List<String> tags = const []}) => NoteDraft(
    environment: n.environment,
    title: n.title,
    body: n.body,
    tags: tags,
    projectId: n.projectId,
    taskId: n.taskId,
  );

  /// The longest title a note takes.
  static const maxTitle = 200;

  /// The longest text a note takes (about fifty pages).
  static const maxBody = 100000;

  final LifeEnvironment environment;
  final String title;
  final String body;

  /// The project it belongs to, if any.
  final String? projectId;

  /// The task it belongs to, if any.
  final String? taskId;

  /// Tag names, without the #.
  final List<String> tags;

  /// The longest tag name.
  static const maxTag = 50;

  /// The most tags a note takes.
  static const maxTags = 20;

  static String _key(String tag) => tag.trim().toLowerCase();

  /// This with [name] added as a tag (cleaned; once only, whatever its
  /// capitals).
  NoteDraft withTag(String name) {
    final clean = cleanTagName(name);
    if (clean.isEmpty || tags.any((t) => _key(t) == _key(clean))) return this;
    return copyWith(tags: [...tags, clean]);
  }

  /// This without the tag [name].
  NoteDraft withoutTag(String name) => copyWith(
    tags: [
      for (final t in tags)
        if (_key(t) != _key(name)) t,
    ],
  );

  NoteDraft copyWith({
    LifeEnvironment? environment,
    String? title,
    String? body,
    List<String>? tags,
    String? Function()? projectId,
    String? Function()? taskId,
  }) => NoteDraft(
    environment: environment ?? this.environment,
    title: title ?? this.title,
    body: body ?? this.body,
    tags: tags ?? this.tags,
    projectId: projectId != null ? projectId() : this.projectId,
    taskId: taskId != null ? taskId() : this.taskId,
  );

  /// Whether nothing has been written.
  bool get isEmpty => title.trim().isEmpty && body.trim().isEmpty;

  /// Whether this says the same as [other] (so there's nothing to lose).
  bool sameAs(NoteDraft other) =>
      environment == other.environment &&
      title.trim() == other.title.trim() &&
      body == other.body &&
      projectId == other.projectId &&
      taskId == other.taskId &&
      tags.length == other.tags.length &&
      {...tags.map(_key)}.containsAll(other.tags.map(_key));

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
    if (tags.length > maxTags) {
      return 'That’s ${tags.length} tags. A note takes up to $maxTags: '
          'remove some.';
    }
    for (final t in tags) {
      if (t.length > maxTag) {
        return 'The tag “#${t.substring(0, 20)}…” is too long. Tags can be '
            'up to $maxTag characters: remove it and add a shorter one.';
      }
    }
    return null;
  }
}
