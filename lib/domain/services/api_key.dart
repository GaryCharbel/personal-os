/// The rules for an Anthropic API key as typed or pasted in Settings › AI.
/// Pure: nothing here stores or sends a key.
///
/// Anthropic doesn't document a key format, so the only hard checks are
/// for what can't be a key at all (nothing, spaces inside, a few
/// characters, quotes or accents). The usual "sk-ant-" start is only a
/// warning: [looksLikeAnthropicKey].
library;

/// Why a typed key can't be saved.
enum ApiKeyProblem {
  empty(
    'Paste your API key first. You can create one in the Claude Console, under API keys.',
  ),
  hasSpaces(
    'The key has a space or a line break inside it. Copy it again from the Claude Console and paste it in one piece.',
  ),
  tooShort(
    'This is too short to be an API key. Copy the whole key from the Claude Console and paste it again.',
  ),
  wrongCharacters(
    'The key has characters an API key never has (quotes, accents or symbols). Copy only the key itself and paste it again.',
  );

  const ApiKeyProblem(this.message);

  /// What's wrong and what to do about it.
  final String message;
}

/// Fewer characters than this can't be an API key.
const minApiKeyLength = 16;

/// [raw] without the spaces and line breaks a paste brings along.
String normalizeKey(String raw) => raw.trim();

final _whitespace = RegExp(r'\s');
final _keyCharacters = RegExp(r'^[A-Za-z0-9_\-.~+/=]+$');

/// What stops [raw] from being saved as a key, or null when nothing does.
/// Spaces around it are ignored (see [normalizeKey]).
ApiKeyProblem? keyProblem(String raw) {
  final key = normalizeKey(raw);
  if (key.isEmpty) return ApiKeyProblem.empty;
  if (_whitespace.hasMatch(key)) return ApiKeyProblem.hasSpaces;
  if (!_keyCharacters.hasMatch(key)) return ApiKeyProblem.wrongCharacters;
  if (key.length < minApiKeyLength) return ApiKeyProblem.tooShort;
  return null;
}

/// Whether [key] starts the way Anthropic's keys usually do. Not a rule:
/// a key that doesn't is saved anyway, with a warning.
bool looksLikeAnthropicKey(String key) =>
    normalizeKey(key).startsWith('sk-ant-');

/// The fixed run of dots that stands for the hidden part of a saved key.
const maskDots = '••••••••';

/// A key shorter than this shows only [maskDots].
const _minMaskedLength = 12;

/// [key] as Settings shows it once saved: at most its first 6 and last 4
/// characters around [maskDots] (a fixed run, so the dots don't tell its
/// length), and never more than a quarter of its characters in all: the
/// end is shown first (up to 4), then the start. A key shorter than 12
/// characters shows only dots.
String maskKey(String key) {
  final k = normalizeKey(key);
  if (k.length < _minMaskedLength) return maskDots;
  final budget = k.length ~/ 4;
  final tail = budget < 4 ? budget : 4;
  final rest = budget - tail;
  final head = rest < 6 ? rest : 6;
  return '${k.substring(0, head)}$maskDots${k.substring(k.length - tail)}';
}

/// What a screen reader says for [masked] (from [maskKey]): "Saved key
/// ending in" and its last 4 characters, or only "Saved key" when fewer
/// are shown. Never the dots.
String maskedKeyLabel(String masked) {
  final at = masked.lastIndexOf(maskDots);
  final tail = at < 0 ? '' : masked.substring(at + maskDots.length);
  return tail.length >= 4 ? 'Saved key ending in $tail' : 'Saved key';
}
