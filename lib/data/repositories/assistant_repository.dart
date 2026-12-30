import 'package:drift/drift.dart';

import '../../domain/services/chat_request.dart';
import '../db/app_database.dart';

/// The values of `ai_messages.status` this app writes.
abstract final class AiMessageStatus {
  /// A person's message, or a complete answer.
  static const sent = 'sent';

  /// An answer still being written (or left so by a crash, until the next
  /// start marks it [failed]).
  static const pending = 'pending';

  /// An answer the person stopped; its text is what arrived.
  static const stopped = 'stopped';

  /// An answer that failed; its text is what arrived before it did.
  static const failed = 'failed';

  /// An answer that reached the longest reply allowed.
  static const cutShort = 'cut_short';

  /// An answer the model declined to give.
  static const refused = 'refused';
}

/// Thrown for a message that can't be kept, with a message that says what
/// to do.
class AssistantException implements Exception {
  const AssistantException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Where a sent message and its answer were kept.
typedef Exchange = ({String conversationId, String answerId});

/// JARVIS's conversations and their messages (`ai_conversations`,
/// `ai_messages`). The current conversation is the newest one; deleting a
/// conversation removes it for good (it doesn't go to the Archive).
class AssistantRepository {
  AssistantRepository(this._db);
  final AppDatabase _db;

  /// The longest title a conversation gets from its first message.
  static const titleLength = 60;

  $AiConversationsTable get _c => _db.aiConversations;
  $AiMessagesTable get _m => _db.aiMessages;

  /// The newest conversation (null when there's none), again whenever it
  /// changes.
  Stream<AiConversation?> watchCurrent() => _currentQuery().watchSingleOrNull();

  /// The newest conversation, or null when there's none.
  Future<AiConversation?> current() => _currentQuery().getSingleOrNull();

  SimpleSelectStatement<$AiConversationsTable, AiConversation>
  _currentQuery() => _db.select(_c)
    ..where((c) => c.deletedAt.isNull())
    ..orderBy([
      (c) => OrderingTerm.desc(c.createdAt),
      // (two made in the same second: the later one)
      (c) => OrderingTerm.desc(c.rowId),
    ])
    ..limit(1);

  /// [conversationId]'s messages, oldest first.
  Stream<List<AiMessage>> watchMessages(String conversationId) =>
      _messagesOf(conversationId).watch();

  SimpleSelectStatement<$AiMessagesTable, AiMessage> _messagesOf(
    String conversationId,
  ) => _db.select(_m)
    ..where((m) => m.conversationId.equals(conversationId))
    ..orderBy([
      (m) => OrderingTerm.asc(m.createdAt),
      (m) => OrderingTerm.asc(m.rowId),
    ]);

  /// A new, empty conversation to start from, made current, created [at].
  /// When the current one is still empty, that one is returned instead.
  Future<String> newConversation({required DateTime at}) =>
      _db.transaction(() async {
        final current = await _currentQuery().getSingleOrNull();
        if (current != null && !await _hasMessages(current.id)) {
          return current.id;
        }
        final id = newId();
        await _db
            .into(_c)
            .insert(
              AiConversationsCompanion.insert(
                id: Value(id),
                createdAt: Value(at),
                updatedAt: Value(at),
              ),
            );
        return id;
      });

  Future<bool> _hasMessages(String conversationId) async {
    final q = _db.selectOnly(_m)
      ..addColumns([_m.id])
      ..where(_m.conversationId.equals(conversationId))
      ..limit(1);
    return (await q.get()).isNotEmpty;
  }

  /// Keeps the person's [text] in [conversationId] (a new conversation
  /// when null) with an empty, pending answer from [model] after it, both
  /// sent [at], in one transaction. A conversation's first message names
  /// it. Throws an [AssistantException] when the conversation is gone.
  Future<Exchange> startExchange({
    String? conversationId,
    required String text,
    required String model,
    required DateTime at,
  }) => _db.transaction(() async {
    final String id;
    if (conversationId == null) {
      id = newId();
      await _db
          .into(_c)
          .insert(
            AiConversationsCompanion.insert(
              id: Value(id),
              createdAt: Value(at),
              updatedAt: Value(at),
            ),
          );
    } else {
      final found = await (_db.select(
        _c,
      )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
      if (found == null || found.deletedAt != null) {
        throw const AssistantException(
          'That conversation was deleted. Start a new conversation and send '
          'your message again.',
        );
      }
      id = conversationId;
    }
    final first = !await _hasMessages(id);
    await (_db.update(_c)..where((c) => c.id.equals(id))).write(
      AiConversationsCompanion(
        lastMessageAt: Value(at),
        updatedAt: Value(at),
        title: first ? Value(titleFrom(text)) : const Value.absent(),
      ),
    );
    await _db
        .into(_m)
        .insert(
          AiMessagesCompanion.insert(
            conversationId: id,
            role: ChatRole.user.name,
            content: Value(text),
            status: const Value(AiMessageStatus.sent),
            source: const Value('user'),
            createdAt: Value(at),
            updatedAt: Value(at),
          ),
        );
    final answerId = newId();
    await _db
        .into(_m)
        .insert(
          AiMessagesCompanion.insert(
            id: Value(answerId),
            conversationId: id,
            role: ChatRole.assistant.name,
            status: const Value(AiMessageStatus.pending),
            source: Value(model),
            createdAt: Value(at),
            updatedAt: Value(at),
          ),
        );
    return (conversationId: id, answerId: answerId);
  });

  /// A conversation's title from its first message: on one line, at most
  /// [titleLength] characters.
  static String titleFrom(String text) {
    final line = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (line.length <= titleLength) return line;
    return '${line.substring(0, titleLength - 1).trimRight()}…';
  }

  /// Puts [text] in the answer [answerId] while it's being written. False
  /// when the answer is gone (its conversation was deleted).
  Future<bool> updateAnswerText(String answerId, String text) async =>
      await (_db.update(_m)..where((m) => m.id.equals(answerId))).write(
        AiMessagesCompanion(content: Value(text)),
      ) >
      0;

  /// Ends the answer [answerId] with its [text] and [status] (one of
  /// [AiMessageStatus]). False when the answer is gone.
  Future<bool> finishAnswer(
    String answerId,
    String text,
    String status,
  ) async =>
      await (_db.update(_m)..where((m) => m.id.equals(answerId))).write(
        AiMessagesCompanion(
          content: Value(text),
          status: Value(status),
          updatedAt: Value(DateTime.now()),
        ),
      ) >
      0;

  /// Empties the answer [answerId] and makes it pending again, from
  /// [model], for a retry. False when it's gone.
  Future<bool> restartAnswer(String answerId, {required String model}) async =>
      await (_db.update(_m)..where((m) => m.id.equals(answerId))).write(
        AiMessagesCompanion(
          content: const Value(''),
          status: const Value(AiMessageStatus.pending),
          source: Value(model),
        ),
      ) >
      0;

  /// The conversation as sent before the answer [answerId]: the person's
  /// messages and the answers they saw (complete, stopped or cut short;
  /// never failed, refused or empty ones). Empty when the answer is gone.
  Future<List<ChatTurn>> turnsBefore(String answerId) async {
    final answer = await (_db.select(
      _m,
    )..where((m) => m.id.equals(answerId))).getSingleOrNull();
    if (answer == null) return const [];
    final all = await _messagesOf(answer.conversationId).get();
    return _turnsOf(all.takeWhile((m) => m.id != answerId));
  }

  /// [conversationId] as sent with the next message (see [turnsBefore]);
  /// empty for a conversation that's gone or has no messages.
  Future<List<ChatTurn>> turnsOf(String conversationId) async =>
      _turnsOf(await _messagesOf(conversationId).get());

  static const _shownAnswers = {
    AiMessageStatus.sent,
    AiMessageStatus.stopped,
    AiMessageStatus.cutShort,
  };

  static List<ChatTurn> _turnsOf(Iterable<AiMessage> messages) => [
    for (final m in messages)
      if (m.role == ChatRole.user.name)
        ChatTurn(ChatRole.user, m.content)
      else if (m.role == ChatRole.assistant.name &&
          _shownAnswers.contains(m.status) &&
          m.content.trim().isNotEmpty)
        ChatTurn(ChatRole.assistant, m.content),
  ];

  /// Marks answers still pending as failed, keeping what arrived: they were
  /// cut off by the app closing or crashing. Returns how many there were.
  Future<int> failInterrupted() =>
      (_db.update(
        _m,
      )..where((m) => m.status.equals(AiMessageStatus.pending))).write(
        const AiMessagesCompanion(status: Value(AiMessageStatus.failed)),
      );

  /// Deletes [conversationId] and its messages for good, in one
  /// transaction. False when it was already gone.
  Future<bool> deleteConversation(String conversationId) =>
      _db.transaction(() async {
        await (_db.delete(
          _m,
        )..where((m) => m.conversationId.equals(conversationId))).go();
        final removed = await (_db.delete(
          _c,
        )..where((c) => c.id.equals(conversationId))).go();
        return removed > 0;
      });
}
