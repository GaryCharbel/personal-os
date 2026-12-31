/// What JARVIS sends with a message: its instructions (the system prompt)
/// and the conversation so far. Pure: the person's name and today's date
/// come in as arguments, so nothing here reads the clock.
///
/// This slice sends nothing of the person's data: the instructions hold
/// only JARVIS's role, the name from Settings › General and today's date.
library;

import 'package:intl/intl.dart';

enum ChatRole { user, assistant }

/// One message of the conversation as sent to the model.
class ChatTurn {
  const ChatTurn(this.role, this.text);

  final ChatRole role;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is ChatTurn && other.role == role && other.text == text;

  @override
  int get hashCode => Object.hash(role, text);

  @override
  String toString() => 'ChatTurn(${role.name}, ${text.length} chars)';
}

/// One request to the model: which [model], its instructions, the
/// conversation ([turns], ending with the person's message) and the
/// longest answer allowed ([maxTokens]).
class ChatRequest {
  const ChatRequest({
    required this.model,
    required this.system,
    required this.turns,
    required this.maxTokens,
  });

  final String model;
  final String system;
  final List<ChatTurn> turns;
  final int maxTokens;
}

/// The name Settings starts with before the person sets theirs: not a
/// name to call anyone by.
const _placeholderName = 'You';

/// JARVIS's instructions for a conversation on [today], addressing the
/// person as [userName] (left out when it's empty or the placeholder).
String jarvisSystemPrompt({required String userName, required DateTime today}) {
  final name = userName.trim().replaceAll(RegExp(r'\s+'), ' ');
  final day = DateFormat('EEEE, d MMMM y').format(today);
  return [
    'You are JARVIS, the assistant built into Personal OS, a personal '
        'productivity app on the user\'s computer.',
    'Be calm, professional, concise and slightly witty. Answer directly, '
        'without filler or exaggerated enthusiasm.',
    if (name.isNotEmpty && name != _placeholderName)
      'Address the user as $name.',
    'Today is $day.',
    'You have no access to the user\'s tasks, calendar, reminders, notes, '
        'projects or any other data in the app yet. If asked about them, say '
        'so plainly; never guess or pretend to know what they contain.',
  ].join('\n');
}

/// How many turns of a conversation are sent at most: older ones stay on
/// screen but aren't sent, which keeps each request's cost bounded.
const maxTurnsSent = 40;

/// [turns] as sent: empty ones dropped, only the latest [maxTurns], and
/// starting with the person's message (the API requires it).
List<ChatTurn> historyForRequest(
  List<ChatTurn> turns, {
  int maxTurns = maxTurnsSent,
}) {
  final kept = [
    for (final t in turns)
      if (t.text.trim().isNotEmpty) t,
  ];
  var start = kept.length > maxTurns ? kept.length - maxTurns : 0;
  while (start < kept.length && kept[start].role != ChatRole.user) {
    start++;
  }
  return kept.sublist(start);
}

/// An upper bound on how many input tokens [request] uses, for reserving
/// its worst-case cost before it's sent (the real count replaces it once
/// Anthropic reports it). Claude's tokenizer works on bytes and never
/// makes a token of less than one, so a token per UTF-8 byte can't be
/// beaten: a token per ASCII character, two for a code unit up to U+07FF,
/// three above it (CJK, a zero-width joiner), and two for each half of a
/// surrogate pair (an emoji's four bytes). On top come
/// [promptAllowanceTokens] for the request and its instructions and
/// [messageAllowanceTokens] for each message (the role markers and the
/// separators between them).
int estimatePromptTokens(ChatRequest request) {
  var tokens = promptAllowanceTokens + _textTokens(request.system);
  for (final t in request.turns) {
    tokens += messageAllowanceTokens + _textTokens(t.text);
  }
  return tokens;
}

/// Tokens allowed for the request itself and the wrapping of its
/// instructions, whatever they say.
const promptAllowanceTokens = 64;

/// Tokens allowed for each message's role and separators.
const messageAllowanceTokens = 16;

/// [text]'s UTF-8 length, counted from its code units (an unpaired
/// surrogate, which is encoded as three bytes, counts three).
int _textTokens(String text) {
  var tokens = 0;
  final units = text.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final u = units[i];
    if (u < 0x80) {
      tokens += 1;
    } else if (u < 0x800) {
      tokens += 2;
    } else if (u >= 0xD800 &&
        u <= 0xDBFF &&
        i + 1 < units.length &&
        units[i + 1] >= 0xDC00 &&
        units[i + 1] <= 0xDFFF) {
      tokens += 4;
      i++;
    } else {
      tokens += 3;
    }
  }
  return tokens;
}
