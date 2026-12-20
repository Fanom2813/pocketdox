// Dart only: compiles the patterns of Go's regexp package (RE2 syntax).

/// Thrown for a pattern that Go does not accept.
class RegExpSyntaxException implements Exception {
  const RegExpSyntaxException(this.code, this.expr);

  final String code;
  final String expr;

  @override
  String toString() => 'error parsing regexp: $code: `$expr`';
}

/// Same as `regexp.Compile`: translates [pattern] to a Dart [RegExp] with the
/// same matches, and throws a [RegExpSyntaxException] for an invalid one.
///
/// Go matches in linear time, Dart can backtrack. So only compile patterns of
/// people that are allowed to change the app.
RegExp compileRegExp(String pattern) {
  final String source = _Translator(pattern).translate();
  try {
    return RegExp(source, unicode: true);
  } on FormatException {
    throw RegExpSyntaxException('invalid or unsupported Perl syntax', pattern);
  }
}

class _Translator {
  _Translator(this.pattern) : src = pattern.runes.toList();

  final String pattern;
  final List<int> src;
  final StringBuffer out = StringBuffer();
  int i = 0;

  // the flags of the current group
  bool fold = false, multiLine = false, dotAll = false, lazy = false;

  bool at(String ch) => i < src.length && src[i] == ch.codeUnitAt(0);

  String text(int from, [int? to]) =>
      String.fromCharCodes(src.sublist(from, to ?? src.length));

  Never fail(String code, String expr) =>
      throw RegExpSyntaxException(code, expr);

  String translate() {
    final List<(bool, bool, bool, bool)> groups = <(bool, bool, bool, bool)>[];
    // whether there is something that can be repeated
    bool repeatable = false;
    int lastRepeat = -1;
    while (i < src.length) {
      final int start = i;
      final String ch = String.fromCharCode(src[i]);
      switch (ch) {
        case '(':
          final (bool, bool, bool, bool) flags = (
            fold,
            multiLine,
            dotAll,
            lazy,
          );
          i++;
          if (!at('?')) {
            out.write('(');
            groups.add(flags);
          } else if (!_groupFlags()) {
            groups.add(flags);
          }
          // else: flags for the rest of the current group, eg. (?i)
          repeatable = false;
          continue;
        case ')':
          if (groups.isEmpty) fail('unexpected )', pattern);
          final (bool, bool, bool, bool) outer = groups.removeLast();
          fold = outer.$1;
          multiLine = outer.$2;
          dotAll = outer.$3;
          lazy = outer.$4;
          out.write(')');
          i++;
        case '|':
          out.write('|');
          i++;
          repeatable = false;
          continue;
        case '*' || '+' || '?' || '{':
          String? op = ch;
          if (ch == '{') {
            op = _repeatRange();
            if (op == null) {
              _literal(src[i++], false);
              repeatable = true;
              continue;
            }
          } else {
            i++;
          }
          if (!repeatable) {
            fail('missing argument to repetition operator', text(start, i));
          }
          if (lastRepeat == start) {
            fail('invalid nested repetition operator', text(lastStart, i));
          }
          bool isLazy = lazy;
          if (at('?')) {
            isLazy = !lazy;
            i++;
          }
          out
            ..write(op)
            ..write(isLazy ? '?' : '');
          lastStart = start;
          lastRepeat = i;
          continue;
        case '[':
          _class();
        case '.':
          out.write(dotAll ? '[^]' : r'[^\n]');
          i++;
        case '^':
          out.write(multiLine ? r'(?:^|(?<=\n))' : '(?:^)');
          i++;
        case r'$':
          out.write(multiLine ? r'(?:(?=\n)|$)' : r'(?:$)');
          i++;
        case r'\':
          _escape();
        default:
          _literal(src[i++], false);
      }
      repeatable = true;
    }
    if (groups.isNotEmpty) fail('missing closing )', pattern);
    return out.toString();
  }

  int lastStart = 0;

  /// Reads `(?...`. Returns true when it only sets flags.
  bool _groupFlags() {
    final String rest = text(i);
    final Match? name = RegExp(r'^\?P?<([^>]*)>').matchAsPrefix(rest);
    if (name != null) {
      final String n = name[1]!;
      if (!RegExp(r'^\w+$').hasMatch(n)) {
        fail('invalid named capture', '(${name[0]}');
      }
      i += name[0]!.length;
      // Dart does not accept a name that starts with a digit
      out.write('(?<${RegExp(r'^\d').hasMatch(n) ? '_$n' : n}>');
      return false;
    }
    if (rest.startsWith('?P<') ||
        rest.startsWith('?<') && !rest.startsWith(RegExp(r'\?<[=!]'))) {
      fail('invalid named capture', '($rest');
    }
    final Match? m = RegExp(
      r'^\?([imsU]*)(?:-([imsU]+))?([:)])',
    ).matchAsPrefix(rest);
    if (m == null || m[3] == ')' && m[1]!.isEmpty && m[2] == null) {
      final Match? bad = RegExp(r'^\?[imsU-]*.?').matchAsPrefix(rest);
      fail('invalid or unsupported Perl syntax', '(${bad?[0] ?? rest}');
    }
    void set(String flags, bool on) {
      if (flags.contains('i')) fold = on;
      if (flags.contains('m')) multiLine = on;
      if (flags.contains('s')) dotAll = on;
      if (flags.contains('U')) lazy = on;
    }

    set(m[1]!, true);
    set(m[2] ?? '', false);
    i += m[0]!.length;
    if (m[3] == ')') return true;
    out.write('(?:');
    return false;
  }

  /// Reads `{n}`, `{n,}` or `{n,m}`. Null when it is a literal `{`.
  String? _repeatRange() {
    int j = i + 1;
    int? number() {
      final int start = j;
      while (j < src.length && src[j] >= 0x30 && src[j] <= 0x39) {
        j++;
      }
      if (start == j || j - start > 1 && src[start] == 0x30) return null;
      return j - start > 4 ? 1001 : int.parse(text(start, j));
    }

    final int? min = number();
    if (min == null || j >= src.length) return null;
    int? max = min;
    if (src[j] == 0x2C) {
      j++;
      if (j < src.length && src[j] == 0x7D) {
        max = null;
      } else {
        max = number();
        if (max == null) return null;
      }
    }
    if (j >= src.length || src[j] != 0x7D) return null;
    final String op = text(i, j + 1);
    if (min > 1000 || max != null && (max > 1000 || max < min)) {
      fail('invalid repeat count', op);
    }
    i = j + 1;
    return op;
  }

  static const String _special = r'^$\.*+?()[]{}|/';

  void _literal(int rune, bool inClass) {
    final String ch = String.fromCharCode(rune);
    if (_special.contains(ch) || inClass && ch == '-') {
      out.write('\\$ch');
      return;
    }
    if (!inClass && fold) {
      final String lower = ch.toLowerCase(), upper = ch.toUpperCase();
      if (lower != upper &&
          lower.runes.length == 1 &&
          upper.runes.length == 1) {
        out.write('[$lower$upper]');
        return;
      }
    }
    if (rune < 0x20 || rune == 0x7F || rune >= 0xD800 && rune <= 0xDFFF) {
      out.write('\\u{${rune.toRadixString(16)}}');
    } else {
      out.write(ch);
    }
  }

  /// Reads an escape outside of a class.
  void _escape() {
    final int start = i;
    if (i + 1 >= src.length) fail('trailing backslash at end of expression', '');
    final String c = String.fromCharCode(src[i + 1]);
    switch (c) {
      case 'A':
        out.write(r'(?<![^])');
        i += 2;
      case 'z':
        out.write(r'(?![^])');
        i += 2;
      case 'b' || 'B':
        out.write('(?:\\$c)');
        i += 2;
      case 'Q':
        i += 2;
        while (i < src.length) {
          if (src[i] == 0x5C && i + 1 < src.length && src[i + 1] == 0x45) {
            i += 2;
            return;
          }
          _literal(src[i++], false);
        }
      case 'E':
        // a lonely \E is not valid in Go
        fail('invalid escape sequence', r'\E');
      default:
        final String? set = _classEscape();
        if (set != null) {
          out.write(switch (set) {
            r'\s' => '[$_space]',
            r'\S' => '[^$_space]',
            _ => set,
          });
          return;
        }
        i = start;
        _literal(_char(), false);
    }
  }

  static const String _space = r'\t\n\f\r ';

  /// Reads `\d`, `\w`, `\s` or `\p{..}`, or returns null.
  String? _classEscape() {
    final String c = String.fromCharCode(src[i + 1]);
    if ('dDwWsS'.contains(c)) {
      i += 2;
      return '\\$c';
    }
    if (c != 'p' && c != 'P') return null;
    final int start = i;
    i += 2;
    if (i >= src.length) {
      fail('invalid character class range', text(start));
    }
    String name;
    if (at('{')) {
      final int end = src.indexOf(0x7D, i);
      if (end < 0) fail('invalid character class range', text(start));
      name = text(i + 1, end);
      i = end + 1;
    } else {
      name = String.fromCharCode(src[i++]);
    }
    bool negative = c == 'P';
    if (name.startsWith('^')) {
      negative = !negative;
      name = name.substring(1);
    }
    if (name == 'Any') return negative ? r'[^\u{0}-\u{10FFFF}]' : '[^]';
    final String prop = name.length <= 2 ? name : 'Script=$name';
    try {
      RegExp('\\p{$prop}', unicode: true);
    } on FormatException {
      fail('invalid character class range', text(start, i));
    }
    return '\\${negative ? 'P' : 'p'}{$prop}';
  }

  /// Reads one escaped character.
  int _char() {
    final int start = i;
    i++;
    if (i >= src.length) fail('trailing backslash at end of expression', '');
    final int c = src[i++];
    Never bad() => fail(
      'invalid escape sequence',
      text(start, i > src.length ? src.length : i),
    );
    if (c >= 0x31 && c <= 0x37) {
      // an octal code needs more digits, a single one is a back reference
      if (i >= src.length || src[i] < 0x30 || src[i] > 0x37) bad();
    }
    if (c >= 0x30 && c <= 0x37) {
      int v = c - 0x30;
      for (int n = 1; n < 3; n++) {
        if (i >= src.length || src[i] < 0x30 || src[i] > 0x37) break;
        v = v * 8 + src[i++] - 0x30;
      }
      return v;
    }
    switch (String.fromCharCode(c)) {
      case 'x':
        if (at('{')) {
          final int end = src.indexOf(0x7D, i);
          final String hex = end < 0 ? '' : text(i + 1, end);
          final int? v = RegExp(r'^[0-9a-fA-F]{1,8}$').hasMatch(hex)
              ? int.parse(hex, radix: 16)
              : null;
          if (v == null || v > 0x10FFFF) {
            i = end < 0 ? src.length : end + 1;
            bad();
          }
          i = end + 1;
          return v;
        }
        final String hex = i + 2 <= src.length ? text(i, i + 2) : '';
        if (!RegExp(r'^[0-9a-fA-F]{2}$').hasMatch(hex)) bad();
        i += 2;
        return int.parse(hex, radix: 16);
      case 'a':
        return 0x07;
      case 'f':
        return 0x0C;
      case 'n':
        return 0x0A;
      case 'r':
        return 0x0D;
      case 't':
        return 0x09;
      case 'v':
        return 0x0B;
    }
    final bool isAlnum =
        c >= 0x30 && c <= 0x39 ||
        c >= 0x41 && c <= 0x5A ||
        c >= 0x61 && c <= 0x7A;
    if (c >= 0x80 || isAlnum) bad();
    return c;
  }

  static const Map<String, String> _posix = <String, String>{
    'alnum': '0-9A-Za-z',
    'alpha': 'A-Za-z',
    'ascii': r'\u{0}-\u{7F}',
    'blank': r'\t ',
    'cntrl': r'\u{0}-\u{1F}\u{7F}',
    'digit': '0-9',
    'graph': '!-~',
    'lower': 'a-z',
    'print': ' -~',
    'punct': r'!-\/:-@\[-`\{-~',
    'space': r'\t\n\v\f\r ',
    'upper': 'A-Z',
    'word': '0-9A-Za-z_',
    'xdigit': '0-9A-Fa-f',
  };
  static const Map<String, String> _posixNot = <String, String>{
    'alnum': r'\u{0}-\/:-@\[-`\{-\u{10FFFF}',
    'alpha': r'\u{0}-@\[-`\{-\u{10FFFF}',
    'ascii': r'\u{80}-\u{10FFFF}',
    'blank': r'\u{0}-\u{8}\u{A}-\u{1F}!-\u{10FFFF}',
    'cntrl': r' -~\u{80}-\u{10FFFF}',
    'digit': r'\D',
    'graph': r'\u{0}- \u{7F}-\u{10FFFF}',
    'lower': r'\u{0}-`\{-\u{10FFFF}',
    'print': r'\u{0}-\u{1F}\u{7F}-\u{10FFFF}',
    'punct': r'\u{0}- 0-9A-Za-z\u{7F}-\u{10FFFF}',
    'space': r'\u{0}-\u{8}\u{E}-\u{1F}!-\u{10FFFF}',
    'upper': r'\u{0}-@\[-\u{10FFFF}',
    'word': r'\W',
    'xdigit': r'\u{0}-\/:-@G-`g-\u{10FFFF}',
  };

  void _class() {
    final int start = i;
    i++;
    out.write('[');
    if (at('^')) {
      out.write('^');
      i++;
    }
    bool first = true;
    while (true) {
      if (i >= src.length) fail('missing closing ]', text(start));
      if (at(']') && !first) {
        i++;
        out.write(']');
        return;
      }
      first = false;
      if (at('[') && i + 1 < src.length && src[i + 1] == 0x3A) {
        final int end = text(i).indexOf(':]', 2);
        if (end > 0) {
          final String name = text(i).substring(2, end);
          final String? set = name.startsWith('^')
              ? _posixNot[name.substring(1)]
              : _posix[name];
          if (set == null) {
            fail('invalid character class range', '[:$name:]');
          }
          out.write(set);
          i += end + 2;
          continue;
        }
      }
      if (at(r'\') && i + 1 < src.length) {
        final String? set = _classEscape();
        if (set != null) {
          out.write(switch (set) {
            r'\s' => _space,
            r'\S' => r'\u{0}-\u{8}\v\u{E}-\u{1F}!-\u{10FFFF}',
            '[^]' => r'\u{0}-\u{10FFFF}',
            _ => set,
          });
          continue;
        }
      }
      final int rangeStart = i;
      final int lo = at(r'\') ? _char() : src[i++];
      int hi = lo;
      // [a-] means (a|-), so check for the closing bracket
      if (i + 1 < src.length && src[i] == 0x2D && src[i + 1] != 0x5D) {
        i++;
        if (at(r'\')) {
          final int escape = i;
          if (i + 1 < src.length && _classEscape() != null) {
            fail('invalid character class range', text(rangeStart, i));
          }
          i = escape;
          hi = _char();
        } else {
          hi = src[i++];
        }
        if (hi < lo) {
          fail('invalid character class range', text(rangeStart, i));
        }
      }
      _range(lo, hi);
      if (fold) _foldRange(lo, hi);
    }
  }

  void _range(int lo, int hi) {
    _literal(lo, true);
    if (hi > lo) {
      out.write('-');
      _literal(hi, true);
    }
  }

  /// Adds the other case of a range.
  void _foldRange(int lo, int hi) {
    void shift(int from, int to, int by) {
      final int a = lo > from ? lo : from;
      final int b = hi < to ? hi : to;
      if (a <= b) _range(a + by, b + by);
    }

    shift(0x61, 0x7A, -32);
    shift(0x41, 0x5A, 32);
    if (lo == hi && lo >= 0x80) {
      final String ch = String.fromCharCode(lo);
      for (final String other in <String>[ch.toLowerCase(), ch.toUpperCase()]) {
        if (other != ch && other.runes.length == 1) {
          _range(other.runes.first, other.runes.first);
        }
      }
    }
  }
}
