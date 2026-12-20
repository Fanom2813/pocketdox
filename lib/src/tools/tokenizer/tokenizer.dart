// Ported from: tools/tokenizer/tokenizer.go
//
// Difference: it reads a string, not a buffered reader. [Tokenizer.scan]
// returns null at the end, where Go returns io.EOF.

import '../cast.dart';
import '../errors.dart';

/// The default token separator characters.
const List<String> defaultSeparators = <String>[','];

const List<int> _whitespace = <int>[
  0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0x85, 0xA0, //
];

/// Creates a new [Tokenizer] from the provided string.
Tokenizer newFromString(String str) => Tokenizer(str);

/// Parses a text into tokens while respecting quotes and parenthesis
/// boundaries.
///
/// ```dart
/// Tokenizer('a, b, (c, d)').scanAll(); // ["a", "b", "(c, d)"]
/// ```
final class Tokenizer {
  Tokenizer(this._data);

  /// The end of the data. Same as in Go, a NUL character ends a token too.
  static const int _eof = 0;

  final String _data;
  int _pos = 0;

  List<int> _separators = const <int>[0x2C];
  bool _keepSeparator = false;
  bool _keepEmptyTokens = false;
  bool _ignoreParenthesis = false;

  /// Sets the separators, each of one character.
  void separators(List<String> separators) {
    _separators = <int>[for (final String s in separators) s.codeUnitAt(0)];
  }

  /// Sets whether to keep the separator as part of the token
  /// (default to false).
  void keepSeparator(bool state) => _keepSeparator = state;

  /// Sets whether to keep the empty tokens (default to false).
  void keepEmptyTokens(bool state) => _keepEmptyTokens = state;

  /// Sets whether to treat the '(' and ')' as regular characters.
  void ignoreParenthesis(bool state) => _ignoreParenthesis = state;

  int _read() => _pos < _data.length ? _data.codeUnitAt(_pos++) : _eof;

  /// Returns the next available token (trimmed!), or null at the end.
  ///
  /// Throws for unbalanced quotes or parenthesis.
  String? scan() {
    while (true) {
      if (_read() == _eof) return null;
      _pos--;
      final String token = _readToken();
      if (token.isNotEmpty || _keepEmptyTokens) return token;
    }
  }

  /// Returns all found tokens.
  List<String> scanAll() {
    final List<String> tokens = <String>[];
    while (true) {
      final String? token = scan();
      if (token == null) return tokens;
      tokens.add(token);
    }
  }

  String _readToken() {
    final int start = _pos;
    int end = start;
    int parenthesis = 0;
    int quote = _eof;
    int prev = _eof;
    while (true) {
      final int ch = _read();
      if (ch == _eof) break;
      // not escaped
      if (prev != 0x5C) {
        if (!_ignoreParenthesis && ch == 0x28 && quote == _eof) {
          parenthesis++;
        } else if (!_ignoreParenthesis &&
            ch == 0x29 &&
            parenthesis > 0 &&
            quote == _eof) {
          parenthesis--;
        } else if (ch == 0x27 || ch == 0x22 || ch == 0x60) {
          if (quote == ch) {
            quote = _eof; // closing quote
          } else if (quote == _eof) {
            quote = ch; // opening quote
          }
        }
      }
      if (parenthesis == 0 && quote == _eof && _separators.contains(ch)) {
        if (_keepSeparator) end++;
        break;
      }
      prev = ch;
      end++;
    }
    if (parenthesis > 0 || quote != _eof) {
      throw MessageException(
        'unbalanced parenthesis or quoted expression: '
        '${goQuote(_data.substring(start, end))}',
      );
    }
    return _trim(start, end);
  }

  bool _isTrimmed(int ch) =>
      _whitespace.contains(ch) && !_separators.contains(ch);

  String _trim(int start, int end) {
    while (start < end && _isTrimmed(_data.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isTrimmed(_data.codeUnitAt(end - 1))) {
      end--;
    }
    return _data.substring(start, end);
  }
}
