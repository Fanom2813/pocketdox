// Dart only: port of fexpr scanner.go.

import '../cast.dart';
import '../errors.dart';

/// A join type operator.
enum JoinOp {
  and('&&'),
  or('||');

  const JoinOp(this.literal);

  final String literal;

  @override
  String toString() => literal;
}

/// An expression sign operator.
enum SignOp {
  eq('='),
  neq('!='),
  like('~'),
  nlike('!~'),
  lt('<'),
  lte('<='),
  gt('>'),
  gte('>='),

  // array/any operators
  anyEq('?='),
  anyNeq('?!='),
  anyLike('?~'),
  anyNlike('?!~'),
  anyLt('?<'),
  anyLte('?<='),
  anyGt('?>'),
  anyGte('?>=');

  const SignOp(this.literal);

  final String literal;

  /// Whether one matching value is enough.
  bool get isAny => index >= SignOp.anyEq.index;

  static final Map<String, SignOp> _byLiteral = <String, SignOp>{
    for (final SignOp op in values) op.literal: op,
  };

  static SignOp? tryParse(String literal) => _byLiteral[literal];

  @override
  String toString() => literal;
}

enum TokenType {
  unexpected,
  eof,
  whitespace,
  join,
  sign,

  /// variable, column name, placeholder, etc.
  identifier,
  function,
  number,

  /// ' or " quoted string
  text,

  /// grouped/nested tokens
  group,
  comment;

  @override
  String toString() => name;
}

/// A single scanned literal (one or more combined characters).
final class Token {
  const Token(this.type, this.literal, [this.meta]);

  final TokenType type;
  final String literal;

  /// The `List<Token>` arguments of a function.
  final Object? meta;

  @override
  String toString() => '{${meta ?? '<nil>'} $type $literal}';
}

const MessageException errInvalidComment = MessageException('invalid comment');

/// A filter and lexical scanner.
final class Scanner {
  Scanner(this._data);

  static const int _maxFuncDepth = 3;

  /// The end of the data. Same as in Go, a NUL character ends it too.
  static const int _eof = 0;

  final String _data;
  int _pos = 0;

  int _read() {
    if (_pos >= _data.length) return _eof;
    return _data.codeUnitAt(_pos++);
  }

  /// Returns the next available token. Throws when it is not valid.
  Token scan() {
    final int start = _pos;
    final int ch = _read();
    if (ch == _eof) return const Token(TokenType.eof, '');
    if (_isWhitespace(ch)) {
      return Token(TokenType.whitespace, _takeWhile(start, _isWhitespace));
    }
    if (ch == 0x28) return _scanGroup(start);
    if (_isIdentifierStart(ch)) {
      _pos = start;
      return _scanIdentifier(_maxFuncDepth);
    }
    if (_isNumberStart(ch)) return _scanNumber(start);
    if (_isTextStart(ch)) return _scanText(start, ch);
    if (_isSign(ch)) {
      final String literal = _takeWhile(start, _isSign);
      if (SignOp.tryParse(literal) == null) {
        throw MessageException('invalid sign operator ${goQuote(literal)}');
      }
      return Token(TokenType.sign, literal);
    }
    if (_isJoin(ch)) {
      final String literal = _takeWhile(start, _isJoin);
      if (literal != '&&' && literal != '||') {
        throw MessageException('invalid join operator ${goQuote(literal)}');
      }
      return Token(TokenType.join, literal);
    }
    if (ch == 0x2F) return _scanComment(start);
    throw MessageException('unexpected character ${_quoteRune(start)}');
  }

  String _takeWhile(int start, bool Function(int ch) test) {
    while (_pos < _data.length && test(_data.codeUnitAt(_pos))) {
      _pos++;
    }
    return _data.substring(start, _pos);
  }

  String _quoteRune(int at) {
    final String ch = String.fromCharCode(_data.substring(at).runes.first);
    if (ch == "'") return r"'\''";
    if (ch == '"') return "'\"'";
    final String quoted = goQuote(ch);
    return "'${quoted.substring(1, quoted.length - 1)}'";
  }

  /// Consumes all contiguous digits
  /// (complex numbers and scientific notations are not supported).
  Token _scanNumber(int start) {
    bool hadDot = false;
    while (_pos < _data.length) {
      final int ch = _data.codeUnitAt(_pos);
      if (!_isDigit(ch)) {
        if (ch != 0x2E || hadDot) break;
        hadDot = true;
      }
      _pos++;
    }
    final String literal = _data.substring(start, _pos);
    // only "-" or ends with "."
    if (literal == '-' || literal.endsWith('.')) {
      throw MessageException('invalid number ${goQuote(literal)}');
    }
    return Token(TokenType.number, literal);
  }

  /// Moves after the closing quote. Returns false when there is none.
  bool _skipText(int quote) {
    while (true) {
      final int ch = _read();
      if (ch == _eof) return false;
      if (ch == quote) return true;
      if (ch == 0x5C && _read() == _eof) return false;
    }
  }

  /// Consumes the quoted text that starts at [start] with [quote].
  Token _scanText(int start, int quote) {
    final bool closed = _skipText(quote);
    final int end = closed
        ? _pos - 1
        : _pos > start + 1 && _data.codeUnitAt(_pos - 1) == _eof
        ? _pos - 1
        : _pos;
    String literal = _data.substring(start + 1, end);
    if (literal.contains(r'\')) literal = _unescape(literal);
    if (!closed) {
      // concatenate the skipped quote to allow easier debugging
      throw MessageException(
        'invalid quoted text ${goQuote(String.fromCharCode(quote) + literal)}',
      );
    }
    return Token(TokenType.text, literal);
  }

  static String _unescape(String s) {
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final int ch = s.codeUnitAt(i);
      if (ch != 0x5C) {
        out.writeCharCode(ch);
        continue;
      }
      i++;
      if (i >= s.length) break;
      final int next = s.codeUnitAt(i);
      switch (next) {
        case 0x6E:
          out.write('\n');
        case 0x74:
          out.write('\t');
        case 0x72:
          out.write('\r');
        case 0x5C || 0x27 || 0x22:
          out.writeCharCode(next);
        default: // not an escape, keep the backslash
          out
            ..write(r'\')
            ..writeCharCode(next);
      }
    }
    return out.toString();
  }

  /// Consumes a single line comment.
  Token _scanComment(int start) {
    if (_read() != 0x2F) throw errInvalidComment;
    while (true) {
      final int ch = _read();
      if (ch == _eof || ch == 0x0A) break;
    }
    return Token(
      TokenType.comment,
      _data.substring(start + 2, _pos).replaceAll('\u0000', '').trim(),
    );
  }

  /// Consumes all contiguous identifier characters.
  Token _scanIdentifier(int funcDepth) {
    final int start = _pos++;
    while (_pos < _data.length) {
      final int ch = _data.codeUnitAt(_pos);
      if (ch == 0x28) {
        final String name = _data.substring(start, _pos);
        if (funcDepth <= 0) {
          throw const MessageException(
            'max nested function arguments reached (max: $_maxFuncDepth)',
          );
        }
        if (!_isValidIdentifier(name)) {
          throw MessageException('invalid function name ${goQuote(name)}');
        }
        _pos++;
        return _scanFunctionArgs(name, funcDepth);
      }
      if (!_isLetter(ch) &&
          !_isDigit(ch) &&
          !_isIdentifierCombine(ch) &&
          ch != 0x5F) {
        break;
      }
      _pos++;
    }
    final String literal = _data.substring(start, _pos);
    if (!_isValidIdentifier(literal)) {
      throw MessageException('invalid identifier ${goQuote(literal)}');
    }
    return Token(TokenType.identifier, literal);
  }

  /// Consumes everything until the matching parenthesis.
  Token _scanGroup(int start) {
    int openGroups = 1;
    while (true) {
      final int at = _pos;
      final int ch = _read();
      if (ch == _eof) break;
      if (ch == 0x28) {
        openGroups++;
      } else if (ch == 0x29) {
        openGroups--;
        if (openGroups == 0) {
          return Token(TokenType.group, _data.substring(start + 1, at));
        }
      } else if (_isTextStart(ch) && !_skipText(ch)) {
        throw MessageException(
          'invalid quoted text ${goQuote(_data.substring(at, _pos))}',
        );
      }
    }
    throw MessageException(
      'invalid formatted group - missing $openGroups closing bracket(s)',
    );
  }

  /// Consumes the arguments of a function, after the opening parenthesis.
  Token _scanFunctionArgs(String funcName, int funcDepth) {
    final String name = goQuote(funcName);
    final List<Token> args = <Token>[];
    bool expectComma = false;

    while (true) {
      final int start = _pos;
      final int ch = _read();
      if (ch == _eof) {
        throw MessageException(
          "invalid or incomplete function $name (expected ')')",
        );
      }
      if (ch == 0x29) return Token(TokenType.function, funcName, args);
      if (_isWhitespace(ch)) continue;
      if (ch == 0x2F) {
        try {
          _scanComment(start);
        } on MessageException catch (e) {
          throw MessageException(
            'failed to scan comment in function $name: $e',
            e,
          );
        }
        continue;
      }

      final bool isComma = ch == 0x2C;
      if (expectComma && !isComma) {
        throw MessageException(
          'expected comma after the last argument in function $name',
        );
      }
      if (!expectComma && isComma) {
        throw MessageException('unexpected comma in function $name');
      }
      expectComma = !isComma;
      if (isComma) continue;

      final String kind;
      if (_isIdentifierStart(ch)) {
        kind = 'identifier';
      } else if (_isNumberStart(ch)) {
        kind = 'number';
      } else if (_isTextStart(ch)) {
        kind = 'text';
      } else {
        throw MessageException(
          'unsupported argument character ${_quoteRune(start)} in function $name',
        );
      }
      try {
        switch (kind) {
          case 'identifier':
            _pos = start;
            args.add(_scanIdentifier(funcDepth - 1));
          case 'number':
            args.add(_scanNumber(start));
          default:
            args.add(_scanText(start, ch));
        }
      } on MessageException catch (e) {
        String literal = _data.substring(start, _pos);
        // only the name of a nested function
        final int open = kind == 'identifier' ? literal.indexOf('(') : -1;
        if (open > 0) literal = literal.substring(0, open);
        throw MessageException(
          'invalid $kind argument ${goQuote(literal)} '
          'in function $name: $e',
          e,
        );
      }
    }
  }
}

// Lexical helpers:
// -------------------------------------------------------------------

bool _isWhitespace(int ch) => ch == 0x20 || ch == 0x09 || ch == 0x0A;

bool _isLetter(int ch) =>
    ch >= 0x61 && ch <= 0x7A || ch >= 0x41 && ch <= 0x5A;

bool _isDigit(int ch) => ch >= 0x30 && ch <= 0x39;

/// single or double quote
bool _isTextStart(int ch) => ch == 0x27 || ch == 0x22;

bool _isNumberStart(int ch) => ch == 0x2D || _isDigit(ch);

/// one of `=?!><~`
bool _isSign(int ch) =>
    ch == 0x3D ||
    ch == 0x3F ||
    ch == 0x21 ||
    ch == 0x3E ||
    ch == 0x3C ||
    ch == 0x7E;

/// `&` or `|`
bool _isJoin(int ch) => ch == 0x26 || ch == 0x7C;

bool _isIdentifierStart(int ch) =>
    _isLetter(ch) || _isIdentifierSpecialStart(ch);

/// one of `@_#`
bool _isIdentifierSpecialStart(int ch) =>
    ch == 0x40 || ch == 0x5F || ch == 0x23;

/// `.` or `:`
bool _isIdentifierCombine(int ch) => ch == 0x2E || ch == 0x3A;

bool _isValidIdentifier(String s) =>
    s.isNotEmpty &&
    // doesn't end with combine character
    !_isIdentifierCombine(s.codeUnitAt(s.length - 1)) &&
    // is not just a special start character
    (s.length != 1 || !_isIdentifierSpecialStart(s.codeUnitAt(0)));
