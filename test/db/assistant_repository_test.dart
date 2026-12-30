import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/data/db/app_database.dart';
import 'package:personal_os/data/repositories/assistant_repository.dart';
import 'package:personal_os/domain/services/chat_request.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late AssistantRepository repo;
  final t0 = DateTime(2027, 1, 4, 9);

  setUp(() {
    db = newTestDatabase();
    repo = AssistantRepository(db);
  });
  tearDown(() => db.close());

  Future<List<AiMessage>> messages(String conversationId) =>
      repo.watchMessages(conversationId).first;

  test('no conversation until the first message is sent', () async {
    expect(await repo.watchCurrent().first, isNull);
  });

  test('a first message creates the conversation, the message and a '
      'pending answer together', () async {
    final x = await repo.startExchange(
      text: 'Plan a sample week',
      model: 'sample-model',
      at: t0,
    );
    final current = await repo.watchCurrent().first;
    expect(current!.id, x.conversationId);
    expect(current.title, 'Plan a sample week');
    expect(current.lastMessageAt, t0);
    final list = await messages(x.conversationId);
    expect(list.map((m) => m.role), ['user', 'assistant']);
    expect(list.first.content, 'Plan a sample week');
    expect(list.first.status, AiMessageStatus.sent);
    expect(list.last.id, x.answerId);
    expect(list.last.status, AiMessageStatus.pending);
    expect(list.last.source, 'sample-model');
    expect(list.last.content, '');
  });

  test('later messages join the same conversation, in order', () async {
    final a = await repo.startExchange(text: 'One', model: 'm', at: t0);
    await repo.finishAnswer(a.answerId, 'Answer one', AiMessageStatus.sent);
    final b = await repo.startExchange(
      conversationId: a.conversationId,
      text: 'Two',
      model: 'm',
      at: t0,
    );
    expect(b.conversationId, a.conversationId);
    final list = await messages(a.conversationId);
    expect(list.map((m) => m.content), ['One', 'Answer one', 'Two', '']);
    // The title stays the first message's.
    expect((await repo.watchCurrent().first)!.title, 'One');
  });

  test('a long first message makes a short title on one line', () async {
    final x = await repo.startExchange(
      text: 'A sample question\nthat goes on ${'and on ' * 20}',
      model: 'm',
      at: t0,
    );
    final title = (await repo.watchCurrent().first)!.title;
    expect(title.length, lessThanOrEqualTo(AssistantRepository.titleLength));
    expect(title, isNot(contains('\n')));
    expect(title, startsWith('A sample question that goes on'));
    expect(x.conversationId, isNotEmpty);
  });

  test('a conversation that is gone cannot take a message', () async {
    expect(
      () => repo.startExchange(
        conversationId: 'missing',
        text: 'Hi',
        model: 'm',
        at: t0,
      ),
      throwsA(isA<AssistantException>()),
    );
    expect(await db.select(db.aiMessages).get(), isEmpty);
  });

  test('the answer text is updated as it arrives, then finished', () async {
    final x = await repo.startExchange(text: 'Hi', model: 'm', at: t0);
    expect(await repo.updateAnswerText(x.answerId, 'Hel'), isTrue);
    expect((await messages(x.conversationId)).last.content, 'Hel');
    expect(
      await repo.finishAnswer(x.answerId, 'Hello', AiMessageStatus.sent),
      isTrue,
    );
    final last = (await messages(x.conversationId)).last;
    expect(last.content, 'Hello');
    expect(last.status, AiMessageStatus.sent);
  });

  test('stopped and failed answers keep their partial text', () async {
    final x = await repo.startExchange(text: 'Hi', model: 'm', at: t0);
    await repo.finishAnswer(x.answerId, 'Part', AiMessageStatus.stopped);
    expect((await messages(x.conversationId)).last.status, 'stopped');
    final y = await repo.startExchange(
      conversationId: x.conversationId,
      text: 'Again',
      model: 'm',
      at: t0,
    );
    await repo.finishAnswer(y.answerId, 'Half', AiMessageStatus.failed);
    final last = (await messages(x.conversationId)).last;
    expect(last.content, 'Half');
    expect(last.status, AiMessageStatus.failed);
  });

  test('a retry empties the failed answer and makes it pending', () async {
    final x = await repo.startExchange(text: 'Hi', model: 'm', at: t0);
    await repo.finishAnswer(x.answerId, 'Half', AiMessageStatus.failed);
    expect(await repo.restartAnswer(x.answerId, model: 'other'), isTrue);
    final last = (await messages(x.conversationId)).last;
    expect(last.status, AiMessageStatus.pending);
    expect(last.content, '');
    expect(last.source, 'other');
    expect(await repo.restartAnswer('missing', model: 'm'), isFalse);
  });

  test('updates to an answer that is gone report it', () async {
    expect(await repo.updateAnswerText('missing', 'x'), isFalse);
    expect(
      await repo.finishAnswer('missing', 'x', AiMessageStatus.sent),
      isFalse,
    );
  });

  test('the turns sent are the conversation up to the answer, without '
      'failed or empty answers', () async {
    final a = await repo.startExchange(text: 'One', model: 'm', at: t0);
    await repo.finishAnswer(a.answerId, 'Answer one', AiMessageStatus.sent);
    final b = await repo.startExchange(
      conversationId: a.conversationId,
      text: 'Two',
      model: 'm',
      at: t0,
    );
    await repo.finishAnswer(b.answerId, 'Broken', AiMessageStatus.failed);
    final c = await repo.startExchange(
      conversationId: a.conversationId,
      text: 'Three',
      model: 'm',
      at: t0,
    );
    await repo.finishAnswer(c.answerId, 'Partial', AiMessageStatus.stopped);
    final d = await repo.startExchange(
      conversationId: a.conversationId,
      text: 'Four',
      model: 'm',
      at: t0,
    );
    expect(await repo.turnsBefore(d.answerId), const [
      ChatTurn(ChatRole.user, 'One'),
      ChatTurn(ChatRole.assistant, 'Answer one'),
      ChatTurn(ChatRole.user, 'Two'),
      ChatTurn(ChatRole.user, 'Three'),
      ChatTurn(ChatRole.assistant, 'Partial'),
      ChatTurn(ChatRole.user, 'Four'),
    ]);
    // Retrying the failed answer sends what came before it.
    expect(await repo.turnsBefore(b.answerId), const [
      ChatTurn(ChatRole.user, 'One'),
      ChatTurn(ChatRole.assistant, 'Answer one'),
      ChatTurn(ChatRole.user, 'Two'),
    ]);
    expect(await repo.turnsBefore('missing'), isEmpty);
    // The next message is sent after everything shown so far.
    await repo.finishAnswer(d.answerId, 'Answer four', AiMessageStatus.sent);
    expect(
      (await repo.turnsOf(a.conversationId)).last,
      const ChatTurn(ChatRole.assistant, 'Answer four'),
    );
    expect(await repo.turnsOf(a.conversationId), hasLength(7));
    expect(await repo.turnsOf('missing'), isEmpty);
  });

  test('answers left pending by a crash are marked failed', () async {
    final x = await repo.startExchange(text: 'Hi', model: 'm', at: t0);
    await repo.updateAnswerText(x.answerId, 'Hal');
    expect(await repo.failInterrupted(), 1);
    final last = (await messages(x.conversationId)).last;
    expect(last.status, AiMessageStatus.failed);
    expect(last.content, 'Hal');
    expect(await repo.failInterrupted(), 0);
  });

  test('a new conversation becomes the current one; an empty one is '
      'reused', () async {
    final a = await repo.startExchange(text: 'Hi', model: 'm', at: t0);
    final fresh = await repo.newConversation(at: t0);
    expect(fresh, isNot(a.conversationId));
    expect((await repo.watchCurrent().first)!.id, fresh);
    expect(await messages(fresh), isEmpty);
    // Asking again while it's still empty gives the same one.
    expect(await repo.newConversation(at: t0), fresh);
    expect(await db.select(db.aiConversations).get(), hasLength(2));
  });

  test('deleting a conversation removes it and its messages', () async {
    final a = await repo.startExchange(text: 'Keep', model: 'm', at: t0);
    final fresh = await repo.newConversation(at: t0);
    final b = await repo.startExchange(
      conversationId: fresh,
      text: 'Delete me',
      model: 'm',
      at: t0,
    );
    expect(await repo.deleteConversation(b.conversationId), isTrue);
    expect(await messages(b.conversationId), isEmpty);
    expect(
      await (db.select(
        db.aiConversations,
      )..where((c) => c.id.equals(b.conversationId))).get(),
      isEmpty,
    );
    // The other one is current again, untouched.
    expect((await repo.watchCurrent().first)!.id, a.conversationId);
    expect(await messages(a.conversationId), hasLength(2));
    expect(await repo.deleteConversation(b.conversationId), isFalse);
  });
}
