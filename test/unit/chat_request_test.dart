import 'dart:convert';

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

    // The bounds below are stated by hand: a byte-level tokenizer can
    // never use more tokens than the text has UTF-8 bytes, so a token per
    // byte (plus the allowances) is safe whatever the text.
    int bytes(String t) => utf8.encode(t).length;
    int alone(String t) => estimatePromptTokens(req('', [user(t)]));

    test('at least a token per ASCII character, whatever it is', () {
      for (final t in [
        '!?.,;:()[]{}<>' * 50, // dense punctuation
        'a b c d e f g h i j ' * 40, // single letters
        '31415926535897932384' * 40, // long digit runs
        'word ' * 400, // ordinary words
      ]) {
        expect(alone(t), greaterThanOrEqualTo(t.length), reason: t);
        expect(alone(t), greaterThanOrEqualTo(bytes(t)), reason: t);
      }
    });

    test('at least a token per UTF-8 byte beyond ASCII', () {
      for (final t in [
        '日本語のテキストとかな漢字' * 20, // CJK: three bytes each
        'Ελληνικά και русский' * 20, // two bytes each
        '👨‍👩‍👧‍👦👩🏽‍💻🏳️‍🌈' * 20, // emoji with joiners and modifiers
        'é' * 300, // single accented letters
      ]) {
        expect(alone(t), greaterThanOrEqualTo(bytes(t)), reason: t);
        expect(
          alone(t),
          greaterThanOrEqualTo(2 * t.codeUnits.where((u) => u > 0x7F).length),
          reason: t,
        );
      }
    });

    test('adds an allowance for each message and for the instructions', () {
      final empty = estimatePromptTokens(req('', const []));
      expect(empty, greaterThanOrEqualTo(promptAllowanceTokens));
      final one = estimatePromptTokens(req('', [user('')]));
      expect(one - empty, greaterThanOrEqualTo(messageAllowanceTokens));
      final system = estimatePromptTokens(req('Be brief.', const []));
      expect(system - empty, greaterThanOrEqualTo(bytes('Be brief.')));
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
