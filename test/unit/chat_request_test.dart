import 'package:flutter_test/flutter_test.dart';
import 'package:personal_os/domain/services/chat_request.dart';

ChatTurn user(String t) => ChatTurn(ChatRole.user, t);
ChatTurn jarvis(String t) => ChatTurn(ChatRole.assistant, t);

void main() {
  group('jarvisSystemPrompt', () {
    test('names the person and today, from what it is given', () {
      final p = jarvisSystemPrompt(
        userName: 'Alex',
        today: DateTime(2026, 3, 5, 23, 59),
      );
      expect(p, contains('JARVIS'));
      expect(p, contains('Alex'));
      expect(p, contains('Thursday, 5 March 2026'));
    });

    test('says plainly that it cannot see the app data yet', () {
      final p = jarvisSystemPrompt(userName: 'Alex', today: DateTime(2026));
      expect(p.toLowerCase(), contains('no access'));
      expect(p.toLowerCase(), contains('tasks'));
    });

    test('leaves the name out when none was set', () {
      for (final name in ['', '   ', 'You']) {
        final p = jarvisSystemPrompt(userName: name, today: DateTime(2026));
        expect(p, isNot(contains('Address the user as')), reason: name);
      }
    });

    test('the name is trimmed and kept to one line', () {
      final p = jarvisSystemPrompt(
        userName: '  Alex\nDoe  ',
        today: DateTime(2026),
      );
      expect(p, contains('Address the user as Alex Doe.'));
    });
  });

  group('historyForRequest', () {
    test('keeps the turns in order', () {
      expect(historyForRequest([user('a'), jarvis('b'), user('c')]), [
        user('a'),
        jarvis('b'),
        user('c'),
      ]);
    });

    test('drops empty turns', () {
      expect(historyForRequest([user('a'), jarvis('  '), user('c')]), [
        user('a'),
        user('c'),
      ]);
    });

    test('keeps only the latest turns, starting with the person', () {
      final turns = [
        for (var i = 0; i < 10; i++) ...[user('q$i'), jarvis('a$i')],
        user('last'),
      ];
      final kept = historyForRequest(turns, maxTurns: 4);
      expect(kept.first.role, ChatRole.user);
      expect(kept.last, user('last'));
      expect(kept.length, lessThanOrEqualTo(4));
      expect(kept, [user('q9'), jarvis('a9'), user('last')]);
    });

    test('an answer first in the history is dropped', () {
      expect(historyForRequest([jarvis('hello'), user('hi')]), [user('hi')]);
    });

    test('nothing to send when no turn is left', () {
      expect(historyForRequest([jarvis('x')]), isEmpty);
    });
  });

  group('estimatePromptTokens', () {
    ChatRequest req(String system, List<ChatTurn> turns) => ChatRequest(
      model: 'sample-model',
      system: system,
      turns: turns,
      maxTokens: 100,
    );

    test('counts on the high side of four characters a token', () {
      final text = 'word ' * 400; // 2000 characters, about 500 tokens
      final n = estimatePromptTokens(req('', [user(text)]));
      expect(n, greaterThanOrEqualTo(2000 ~/ 3));
    });

    test('counts text beyond ASCII a token a character', () {
      final n = estimatePromptTokens(req('', [user('日本語のテキスト')]));
      expect(n, greaterThanOrEqualTo(8));
    });

    test('grows with the instructions and every message', () {
      final one = estimatePromptTokens(req('abc', [user('hi')]));
      final two = estimatePromptTokens(req('abc', [user('hi'), jarvis('yo')]));
      final longer = estimatePromptTokens(req('abc' * 30, [user('hi')]));
      expect(two, greaterThan(one));
      expect(longer, greaterThan(one));
      expect(estimatePromptTokens(req('', const [])), greaterThan(0));
    });
  });
}
