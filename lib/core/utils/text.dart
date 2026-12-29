import 'package:flutter/widgets.dart' show StringCharacters;

/// How many characters [s] shows on screen: an emoji or an accented letter
/// built from several code points counts once (what a person counts, and
/// what a text field's counter shows).
int visibleLength(String s) => s.characters.length;
