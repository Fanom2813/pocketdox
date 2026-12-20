// Ported from: tools/security/random_by_regex.go
// Dart has no parser for Go regular expressions, so the needed part of Go's
// regexp/syntax is in this file. Parsed patterns are cached, because the default
// record id is made by a pattern on every create.
import 'random.dart';

const int _defaultMaxRepeat = 6;
const int _maxCachedPatterns = 128;

/// The flags of Go's `regexp/syntax`.
abstract final class SyntaxFlags {
  static const int foldCase = 1;
  static const int literal = 2;
  static const int classNL = 4;
  static const int dotNL = 8;
  static const int oneLine = 16;
  static const int nonGreedy = 32;
  static const int perlX = 64;
  static const int unicodeGroups = 128;
  static const int matchNL = classNL | dotNL;
  static const int perl = classNL | oneLine | perlX | unicodeGroups;
  static const int posix = 0;
}

final Map<(String, int), _Node> _cache = <(String, int), _Node>{};

/// Generates a random string matching the regex [pattern].
/// Without [flags] it uses [SyntaxFlags.perl].
///
/// NB! While the source of the randomness is cryptographic, this method is not
/// recommended to be used on its own in critical secure contexts because the
/// generated length could vary too much on the used pattern and may not be as
/// secure as simply calling [randomString]. If you still insist on using it for
/// such purposes, consider at least a large enough minimum length for the
/// generated string, e.g. `[a-z0-9]{30}`.
///
/// Throws a [FormatException] when the pattern is not valid or not supported.
String randomStringByRegex(String pattern, [List<int> flags = const <int>[]]) {
  int all = flags.isEmpty ? SyntaxFlags.perl : 0;
  for (final int f in flags) {
    all |= f;
  }
  final (String, int) key = (pattern, all);
  _Node? node = _cache[key];
  if (node == null) {
    node = _Parser(pattern, all).parse();
    if (_cache.length >= _maxCachedPatterns) _cache.clear();
    _cache[key] = node;
  }
  final StringBuffer sb = StringBuffer();
  node.write(sb);
  return sb.toString();
}

sealed class _Node {
  const _Node();
  void write(StringBuffer sb);

  /// How often the biggest nested repetition copies something.
  int get copies => 1;
}

/// An operator with no random output (the numbers are the Go `syntax.Op` ones).
class _Unsupported extends _Node {
  const _Unsupported(this.op);
  static const _Unsupported emptyMatch = _Unsupported(2);
  final int op;

  @override
  void write(StringBuffer sb) =>
      throw FormatException('unsupported pattern operator $op');
}

class _Literal extends _Node {
  const _Literal(this.rune);
  final int rune;

  @override
  void write(StringBuffer sb) => sb.writeCharCode(rune);
}

class _CharClass extends _Node {
  _CharClass(this.pairs) {
    int total = 0;
    for (int i = 0; i < pairs.length; i += 2) {
      sizes.add(total += pairs[i + 1] - pairs[i] + 1);
    }
  }

  /// Start and end of each range.
  final List<int> pairs;

  /// Cumulative sizes of the ranges.
  final List<int> sizes = <int>[];

  @override
  void write(StringBuffer sb) {
    if (sizes.isEmpty) throw const FormatException('no runes to choose from');
    final int n = randomNumber(sizes.last);
    int i = 0;
    while (n >= sizes[i]) {
      i++;
    }
    final int rune = pairs[i * 2] + n - (i == 0 ? 0 : sizes[i - 1]);
    // surrogates can not be written as UTF-8
    sb.writeCharCode(rune >= 0xd800 && rune <= 0xdfff ? 0xfffd : rune);
  }
}

/// Any character is one of `[A-Za-z0-9]`.
final _CharClass _anyChar = _CharClass(<int>[65, 90, 97, 122, 48, 57]);

class _Any extends _Node {
  const _Any();

  @override
  void write(StringBuffer sb) => _anyChar.write(sb);
}

class _Concat extends _Node {
  _Concat(this.subs);
  final List<_Node> subs;

  @override
  void write(StringBuffer sb) {
    for (final _Node s in subs) {
      s.write(sb);
    }
  }

  @override
  late final int copies = _maxCopies(subs);
}

class _Alternate extends _Node {
  _Alternate(this.subs);
  final List<_Node> subs;

  @override
  void write(StringBuffer sb) => subs[randomNumber(subs.length)].write(sb);

  @override
  late final int copies = _maxCopies(subs);
}

int _maxCopies(List<_Node> subs) {
  int max = 1;
  for (final _Node s in subs) {
    if (s.copies > max) max = s.copies;
  }
  return max;
}

class _Repeat extends _Node {
  _Repeat(this.sub, this.min, this.max);
  final _Node sub;
  final int min;

  /// -1 for no limit
  final int max;

  @override
  void write(StringBuffer sb) {
    int top = max < 0 ? _defaultMaxRepeat : max;
    if (top < min) top = min;
    int n = min;
    if (top != min) n += randomNumber(top - min);
    for (int i = 0; i < n; i++) {
      sub.write(sb);
    }
  }

  @override
  late final int copies = (max > min ? max : (min < 1 ? 1 : min)) * sub.copies;
}

const List<int> _digits = <int>[48, 57];
const List<int> _spaces = <int>[9, 10, 12, 13, 32, 32];
const List<int> _words = <int>[48, 57, 65, 90, 95, 95, 97, 122];
const Map<String, List<int>> _posixGroups = <String, List<int>>{
  'alnum': <int>[48, 57, 65, 90, 97, 122],
  'alpha': <int>[65, 90, 97, 122],
  'ascii': <int>[0, 127],
  'blank': <int>[9, 9, 32, 32],
  'cntrl': <int>[0, 31, 127, 127],
  'digit': _digits,
  'graph': <int>[33, 126],
  'lower': <int>[97, 122],
  'print': <int>[32, 126],
  'punct': <int>[33, 47, 58, 64, 91, 96, 123, 126],
  'space': <int>[9, 13, 32, 32],
  'upper': <int>[65, 90],
  'word': _words,
  'xdigit': <int>[48, 57, 65, 70, 97, 102],
};

final RegExp _hexRegex = RegExp(r'^[0-9a-fA-F]+$');
final RegExp _nameRegex = RegExp(r'^\w+$');

class _Parser {
  _Parser(this.source, this.flags) : runes = source.runes.toList();

  final String source;
  final List<int> runes;
  int flags;
  int i = 0;
  int depth = 0;

  bool _has(int flag) => flags & flag != 0;
  int get _c => _at(0);
  int _at(int offset) => i + offset < runes.length ? runes[i + offset] : -1;
  String _text(int start, [int? end]) =>
      String.fromCharCodes(runes, start, end ?? runes.length);

  Never _fail(String code, String expr) =>
      throw FormatException('error parsing regexp: $code: `$expr`');

  _Node parse() {
    if (_has(SyntaxFlags.literal)) {
      return _join(runes.map(_literal).toList());
    }
    final _Node node = _alternation();
    if (i < runes.length) _fail('unexpected )', source);
    return node;
  }

  _Node _literal(int rune) {
    int min = rune;
    if (_has(SyntaxFlags.foldCase)) {
      for (final int r in _folds(rune)) {
        if (r < min) min = r;
      }
    }
    return _Literal(min);
  }

  _Node _alternation() {
    final List<_Node> options = <_Node>[_concat()];
    while (_c == 0x7c) {
      i++;
      final _Node next = _concat(), last = options.last;
      final List<int>? a = _runesOf(last), b = _runesOf(next);
      if (a != null && b != null) {
        // Go merges neighbour characters in one class
        options.last = _CharClass(_clean(<int>[...a, ...b]));
      } else {
        options.add(next);
      }
    }
    return options.length == 1 ? options.first : _Alternate(options);
  }

  static List<int>? _runesOf(_Node n) => switch (n) {
    _Literal(:final int rune) => <int>[rune, rune],
    _CharClass(:final List<int> pairs) => pairs,
    _ => null,
  };

  _Node _concat() {
    final List<_Node> subs = <_Node>[];
    int lastRepeat = -1; // where the previous repetition operator starts
    while (i < runes.length) {
      final int c = runes[i], start = i;
      bool repeat = false;
      switch (c) {
        case 0x7c || 0x29: // | )
          return _join(subs);
        case 0x28: // (
          final _Node? group = _group();
          if (group != null) subs.add(group);
        case 0x5b: // [
          subs.add(_charClass());
        case 0x2e: // .
          i++;
          subs.add(const _Any());
        case 0x5e: // ^
          i++;
          subs.add(_Unsupported(_has(SyntaxFlags.oneLine) ? 9 : 7));
        case 0x24: // $
          i++;
          subs.add(_Unsupported(_has(SyntaxFlags.oneLine) ? 10 : 8));
        case 0x2a || 0x2b || 0x3f: // * + ?
          i++;
          repeat = true;
          _repeat(subs, c == 0x2b ? 1 : 0, c == 0x3f ? 1 : -1, start, lastRepeat);
        case 0x7b: // {
          final (int, int)? range = _repeatRange();
          if (range == null) {
            i = start + 1;
            subs.add(_literal(c));
            break;
          }
          final (int min, int max) = range;
          if (min < 0 || min > 1000 || max > 1000 || max >= 0 && min > max) {
            _fail('invalid repeat count', _text(start, i));
          }
          repeat = true;
          _repeat(subs, min, max, start, lastRepeat);
          if (subs.last.copies > 1000) {
            _fail('invalid repeat count', _text(start, i));
          }
        case 0x5c: // \
          _backslash(subs);
        default:
          i++;
          subs.add(_literal(c));
      }
      lastRepeat = repeat ? start : -1;
    }
    return _join(subs);
  }

  static _Node _join(List<_Node> subs) => switch (subs.length) {
    0 => _Unsupported.emptyMatch,
    1 => subs.first,
    _ => _Concat(subs),
  };

  void _repeat(List<_Node> subs, int min, int max, int start, int lastRepeat) {
    if (_has(SyntaxFlags.perlX)) {
      if (_c == 0x3f) i++; // non greedy
      if (lastRepeat >= 0) {
        _fail('invalid nested repetition operator', _text(lastRepeat, i));
      }
    }
    if (subs.isEmpty) {
      _fail('missing argument to repetition operator', _text(start, i));
    }
    subs.last = _Repeat(subs.last, min, max);
  }

  /// `{n}`, `{n,}` or `{n,m}`. Null when it is not a repetition.
  (int, int)? _repeatRange() {
    i++;
    int? min = _int();
    if (min == null) return null;
    int? max = min;
    if (_c == 0x2c) {
      i++;
      if (_c == 0x7d) {
        max = -1;
      } else {
        max = _int();
        if (max == null) return null;
        if (max < 0) min = -1; // too big
      }
    }
    if (_c != 0x7d) return null;
    i++;
    return (min, max);
  }

  int? _int() {
    final int start = i;
    while (_c >= 48 && _c <= 57) {
      i++;
    }
    if (i == start || i - start >= 2 && runes[start] == 48) return null;
    return i - start >= 9 ? -1 : int.parse(_text(start, i));
  }

  /// Reads a group. Null when it only sets flags, like `(?i)`.
  _Node? _group() {
    final int start = i++, outer = flags;
    if (_has(SyntaxFlags.perlX) && _c == 0x3f) {
      final bool p = _at(1) == 0x50 && _at(2) == 0x3c; // (?P<name>
      if (p || _at(1) == 0x3c) {
        i += p ? 3 : 2;
        final int end = runes.indexOf(0x3e, i);
        if (end < 0) _fail('invalid named capture', _text(start));
        if (!_nameRegex.hasMatch(_text(i, end))) {
          _fail('invalid named capture', _text(start, end + 1));
        }
        i = end + 1;
      } else if (_groupFlags(start)) {
        return null;
      }
    }
    if (++depth > 1000) _fail('expression nests too deeply', source);
    final _Node node = _alternation();
    if (_c != 0x29) _fail('missing closing )', source);
    i++;
    depth--;
    flags = outer;
    return node;
  }

  static const String _badGroup = 'invalid or unsupported Perl syntax';

  /// Reads `?flags:` or `?flags)`. True when the group ends here.
  bool _groupFlags(int start) {
    bool negative = false, sawFlag = false;
    int next = flags;
    for (i++; i < runes.length;) {
      final int c = runes[i++];
      int flag = 0;
      switch (c) {
        case 0x69: // i
          flag = SyntaxFlags.foldCase;
        case 0x6d: // m, the opposite of oneLine
          flag = SyntaxFlags.oneLine;
        case 0x73: // s
          flag = SyntaxFlags.dotNL;
        case 0x55: // U
          flag = SyntaxFlags.nonGreedy;
        case 0x2d: // -
          if (negative) _fail(_badGroup, _text(start, i));
          negative = true;
          sawFlag = false;
          continue;
        case 0x3a || 0x29: // : )
          if (negative && !sawFlag) _fail(_badGroup, _text(start, i));
          flags = next;
          return c == 0x29;
        default:
          _fail(_badGroup, _text(start, i));
      }
      sawFlag = true;
      next = negative == (c == 0x6d) ? next | flag : next & ~flag;
    }
    _fail('missing closing )', source);
  }

  void _backslash(List<_Node> subs) {
    final int c = _at(1);
    if (_has(SyntaxFlags.perlX)) {
      final int op = switch (c) {
        0x41 => 9, // \A
        0x62 => 11, // \b
        0x42 => 12, // \B
        0x7a => 10, // \z
        _ => 0,
      };
      if (op != 0) {
        i += 2;
        subs.add(_Unsupported(op));
        return;
      }
      if (c == 0x43) _fail('invalid escape sequence', r'\C');
      if (c == 0x51) {
        // \Q ... \E
        for (i += 2; i < runes.length; i++) {
          if (runes[i] == 0x5c && _at(1) == 0x45) {
            i += 2;
            return;
          }
          subs.add(_literal(runes[i]));
        }
        return;
      }
    }
    final List<int>? group = _escapedGroup();
    subs.add(group != null ? _CharClass(group) : _literal(_escape()));
  }

  /// `\d`, `\w`, `\s`, `\p{..}` and their negations. Null for other escapes.
  List<int>? _escapedGroup() {
    final int c = _at(1);
    if (_has(SyntaxFlags.perlX)) {
      final List<int>? perl = switch (c) {
        0x64 => _digits,
        0x44 => _negate(_digits),
        0x73 => _spaces,
        0x53 => _negate(_spaces),
        0x77 => _words,
        0x57 => _negate(_words),
        _ => null,
      };
      if (perl != null) {
        i += 2;
        return perl;
      }
    }
    if (!_has(SyntaxFlags.unicodeGroups) || c != 0x70 && c != 0x50) return null;
    final int start = i;
    i += 2;
    String name = '';
    if (_c == 0x7b) {
      final int end = runes.indexOf(0x7d, i);
      if (end < 0) _fail('invalid character class range', _text(start));
      name = _text(i + 1, end);
      i = end + 1;
    } else if (i < runes.length) {
      name = _text(i, i + 1);
      i++;
    }
    final bool caret = name.startsWith('^');
    if (caret) name = name.substring(1);
    final List<int>? pairs = _unicodeGroup(name);
    if (pairs == null) {
      _fail('invalid character class range', _text(start, i));
    }
    return (c == 0x50) != caret ? _negate(pairs) : pairs;
  }

  int _escape() {
    final int start = i++;
    if (i >= runes.length) _fail('trailing backslash at end of expression', '');
    final int c = runes[i++];
    if (c >= 0x31 && c <= 0x37 && !(_c >= 0x30 && _c <= 0x37)) {
      _fail('invalid escape sequence', _text(start, i)); // a back reference
    }
    if (c >= 0x30 && c <= 0x37) {
      int value = c - 0x30;
      for (int n = 0; n < 2 && _c >= 0x30 && _c <= 0x37; n++) {
        value = value * 8 + runes[i++] - 0x30;
      }
      return value;
    }
    switch (c) {
      case 0x78: // \x7f or \x{10ffff}
        final bool braces = _c == 0x7b;
        final int from = braces ? i + 1 : i;
        final int end = braces ? runes.indexOf(0x7d, i) : i + 2;
        final String hex = end > from && end <= runes.length
            ? _text(from, end)
            : '';
        if (hex.length <= 8 && _hexRegex.hasMatch(hex)) {
          final int value = int.parse(hex, radix: 16);
          if (value <= 0x10ffff) {
            i = braces ? end + 1 : end;
            return value;
          }
        }
      case 0x61:
        return 7;
      case 0x66:
        return 12;
      case 0x6e:
        return 10;
      case 0x72:
        return 13;
      case 0x74:
        return 9;
      case 0x76:
        return 11;
      default:
        final bool alnum =
            c >= 48 && c <= 57 || c >= 65 && c <= 90 || c >= 97 && c <= 122;
        if (c < 0x80 && !alnum) return c;
    }
    _fail('invalid escape sequence', _text(start, i));
  }

  _Node _charClass() {
    final int start = i++;
    final bool negative = _c == 0x5e;
    if (negative) i++;
    final List<int> pairs = <int>[
      // without classNL a negated class does not match a new line
      if (negative && !_has(SyntaxFlags.classNL)) ...<int>[10, 10],
    ];
    for (bool first = true; _c != 0x5d || first; first = false) {
      if (i >= runes.length) _fail('missing closing ]', _text(start));
      // POSIX: - is only okay unescaped as first or last in class.
      if (_c == 0x2d && !_has(SyntaxFlags.perlX) && !first && _at(1) != 0x5d) {
        _fail('invalid character class range', '-');
      }
      if (_c == 0x5b && _at(1) == 0x3a) {
        final String rest = _text(i);
        final int end = rest.indexOf(':]', 2);
        if (end >= 0) {
          final String full = rest.substring(0, end + 2);
          final bool not = full.startsWith('[:^');
          final List<int>? group = _posixGroups[rest.substring(not ? 3 : 2, end)];
          if (group == null) _fail('invalid character class range', full);
          i += full.runes.length;
          pairs.addAll(not ? _negate(group) : group);
          continue;
        }
      }
      if (_c == 0x5c) {
        final List<int>? group = _escapedGroup();
        if (group != null) {
          pairs.addAll(group);
          continue;
        }
      }
      final int from = i, lo = _classChar(start);
      int hi = lo;
      if (_c == 0x2d && _at(1) != 0x5d && _at(1) != -1) {
        i++;
        hi = _classChar(start);
        if (hi < lo) _fail('invalid character class range', _text(from, i));
      }
      pairs
        ..add(lo)
        ..add(hi);
      if (_has(SyntaxFlags.foldCase)) {
        for (int r = lo; r <= hi && r <= 0x1e943; r++) {
          for (final int f in _folds(r)) {
            pairs
              ..add(f)
              ..add(f);
          }
        }
      }
    }
    i++;
    return _CharClass(negative ? _negate(pairs) : _clean(pairs));
  }

  int _classChar(int start) {
    if (i >= runes.length) _fail('missing closing ]', _text(start));
    return _c == 0x5c ? _escape() : runes[i++];
  }
}

/// The other cases of [rune].
List<int> _folds(int rune) {
  if (rune < 65 ||
      rune > 90 && rune < 97 ||
      rune > 122 && rune < 0xb5 ||
      rune >= 0xd800 && rune <= 0xdfff) {
    return const <int>[];
  }
  final String s = String.fromCharCode(rune);
  return <int>[
    for (final String o in <String>[s.toUpperCase(), s.toLowerCase()])
      if (o != s && o.runes.length == 1) o.runes.first,
  ];
}

/// Sorts the ranges and joins the ones that touch.
List<int> _clean(List<int> pairs) {
  final List<(int, int)> ranges = <(int, int)>[
    for (int i = 0; i < pairs.length; i += 2) (pairs[i], pairs[i + 1]),
  ]..sort(((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));
  final List<int> out = <int>[];
  for (final (int lo, int hi) in ranges) {
    if (out.isNotEmpty && lo <= out.last + 1) {
      if (hi > out.last) out.last = hi;
    } else {
      out
        ..add(lo)
        ..add(hi);
    }
  }
  return out;
}

List<int> _negate(List<int> pairs) {
  final List<int> clean = _clean(pairs), out = <int>[];
  int next = 0;
  for (int i = 0; i < clean.length; i += 2) {
    if (clean[i] > next) {
      out
        ..add(next)
        ..add(clean[i] - 1);
    }
    next = clean[i + 1] + 1;
  }
  if (next <= 0x10ffff) {
    out
      ..add(next)
      ..add(0x10ffff);
  }
  return out;
}

/// The ranges of a Unicode category or script, read with Dart's own tables.
/// Null when the name is not known.
List<int>? _unicodeGroup(String name) {
  if (name == 'Any') return <int>[0, 0x10ffff];
  if (!_nameRegex.hasMatch(name)) return null;
  RegExp? re;
  for (final String p in <String>[name, 'Script=$name']) {
    try {
      re = RegExp('\\p{$p}+', unicode: true);
      break;
    } on FormatException {
      continue;
    }
  }
  if (re == null) return null;
  final StringBuffer all = StringBuffer();
  for (int r = 0; r <= 0x10ffff; r++) {
    if (r < 0xd800 || r > 0xdfff) all.writeCharCode(r);
  }
  final List<int> out = <int>[];
  for (final Match m in re.allMatches(all.toString())) {
    final String s = m[0]!;
    final RuneIterator last = RuneIterator.at(s, s.length)..movePrevious();
    out
      ..add(s.runes.first)
      ..add(last.current);
  }
  return _clean(out);
}
