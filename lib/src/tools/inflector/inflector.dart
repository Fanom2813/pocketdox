// Ported from: tools/inflector/inflector.go

import '../go_regexp.dart';

export 'singularize.dart';

/// Converts the first character of a string into uppercase.
String ucFirst(String str) {
  if (str.isEmpty) return '';
  final int c = str.codeUnitAt(0);
  if (c >= 0x61 && c <= 0x7A) {
    return String.fromCharCode(c - 32) + str.substring(1);
  }
  if (c < 0x80) return str;
  final String first = String.fromCharCode(str.runes.first);
  return upperRune(first) + str.substring(first.length);
}

/// The upper case of one character. Go keeps a character that has no single
/// upper case form (eg. "ß").
String upperRune(String ch) {
  final String up = ch.toUpperCase();
  return up.runes.length == 1 ? up : ch;
}

bool _isWord(int c) =>
    c >= 0x61 && c <= 0x7A ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x30 && c <= 0x39 ||
    c == 0x5F;

bool _isColumnChar(int c) =>
    _isWord(c) ||
    c == 0x2E || // .
    c == 0x2A || // *
    c == 0x2D || // -
    c == 0x40 || // @
    c == 0x23; //   #

/// Strips invalid db identifier characters.
String columnify(String str) {
  int i = 0;
  while (i < str.length && _isColumnChar(str.codeUnitAt(i))) {
    i++;
  }
  if (i == str.length) return str; // nothing to strip
  final StringBuffer result = StringBuffer(str.substring(0, i));
  for (; i < str.length; i++) {
    final int c = str.codeUnitAt(i);
    if (_isColumnChar(c)) result.writeCharCode(c);
  }
  return result.toString();
}

/// Converts and normalizes string into a sentence.
String sentenize(String str) {
  final String s = ucFirst(str.trim());
  if (s.isEmpty || s.endsWith('.') || s.endsWith('?') || s.endsWith('!')) {
    return s;
  }
  return '$s.';
}

/// Removes all characters satisfying [removePattern].
/// Throws if the pattern is not a valid regex string.
String sanitize(String str, String removePattern) =>
    str.replaceAll(compileRegExp(removePattern), '');

final RegExp _snakecaseSplit = RegExp(r'[\W_]+');

bool _isUpper(String ch) => ch != ch.toLowerCase() && ch == ch.toUpperCase();

/// Removes all non word characters and converts any english text into a
/// snakecase. "ABBREVIATIONS" are preserved, eg. "myTestDB" will become
/// "my_test_db".
String snakecase(String str) {
  final StringBuffer result = StringBuffer();
  for (final String word in str.split(_snakecaseSplit)) {
    if (word.isEmpty) continue;
    if (result.isNotEmpty) result.write('_');
    // the words have ASCII letters only
    for (int i = 0; i < word.length; i++) {
      if (i > 0 && _isUpper(word[i]) && !_isUpper(word[i - 1])) {
        result.write('_');
      }
      result.write(word[i]);
    }
  }
  return result.toString().toLowerCase();
}

final RegExp _letterOrNumber = RegExp(r'^[\p{L}\p{N}]$', unicode: true);

/// Converts the provided string to its "CamelCased" version
/// (non alphanumeric characters are removed).
///
/// For example: `camelize("send_email")` is "SendEmail".
String camelize(String str) {
  final StringBuffer result = StringBuffer();
  bool isPrevSpecial = false;
  for (final int rune in str.runes) {
    final String c = String.fromCharCode(rune);
    if (!_letterOrNumber.hasMatch(c)) {
      isPrevSpecial = true;
      continue;
    }
    if (isPrevSpecial || result.isEmpty) {
      isPrevSpecial = false;
      result.write(upperRune(c));
    } else {
      result.write(c);
    }
  }
  return result.toString();
}
