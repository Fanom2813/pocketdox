// No upstream file: the Go library github.com/gabriel-vasile/mimetype, which decides
// the stored content type and the "mimeTypes" validation of file fields.
// Copyright (c) 2018-2020 Gabriel Vasile. MIT licence.
import 'dart:convert';
import 'dart:math';

import 'mimetype_cdf.dart';

/// The number of bytes that the detection looks at.
const int readLimit = 4096;

/// A detected file type.
class MIME {
  MIME._(this._mime, this._extension, this._detector, [this._children = const <MIME>[], this._aliases = const <String>[]]) {
    for (final MIME c in _children) {
      c._parent = this;
    }
  }

  final String _mime;
  final String _extension;
  final bool Function(String s) _detector;
  final List<MIME> _children;
  final List<String> _aliases;
  MIME? _parent;

  /// The string representation of the MIME type, e.g., "application/zip".
  @override
  String toString() => _mime;

  /// The file extension with the leading dot, or an empty text.
  String extension() => _extension;

  /// The more general type, e.g. "application/zip" for a docx file.
  MIME? parent() => _parent;

  /// Is checks whether this MIME type, or any of its aliases, is equal to the
  /// [expected] MIME type. MIME type equality test is done on the "type/subtype"
  /// section, ignores any optional MIME parameters, ignores any leading and
  /// trailing whitespace, and is case insensitive.
  bool is_(String expected) {
    final String want = _mediaType(expected);
    return want == _mediaType(_mime) || _aliases.contains(want);
  }

  static String _mediaType(String s) => s.split(';').first.trim().toLowerCase();

  MIME _match(String s) {
    for (final MIME c in _children) {
      if (c._detector(s)) return c._match(s);
    }
    final String charset = switch (_mime) {
      'text/plain' => _fromPlain(_cut(s, 1024)),
      'text/html' => _fromHtml(_cut(s, 1024)),
      'text/xml' => _fromXml(_cut(s, 1024)),
      _ => '',
    };
    if (charset == '') return this;
    return MIME._('$_mime; charset=$charset', _extension, _detector, const <MIME>[], _aliases).._parent = _parent;
  }
}

/// Returns the MIME type found from the provided bytes. Only the first
/// [readLimit] bytes are used.
MIME detect(List<int> bytes) =>
    // one char per byte, so the fast text methods work on binary data
    _root._match(String.fromCharCodes(bytes, 0, min(bytes.length, readLimit)));

String _cut(String s, int max) => s.length > max ? s.substring(0, max) : s;

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

typedef _Detector = bool Function(String s);

_Detector _pre(String sig) =>
    (String s) => s.startsWith(sig);
_Detector _any(List<String> sigs) =>
    (String s) => sigs.any(s.startsWith);
_Detector _at(int offset, String sig) =>
    (String s) => s.length > offset && s.startsWith(sig, offset);
_Detector _re(RegExp re) => re.hasMatch;

/// RIFF and FORM files.
_Detector _iff(String container, String format) =>
    (String s) => s.length > 12 && s.startsWith(container) && s.startsWith(format, 8);

/// The brands of mp4 like files.
_Detector _ftyp(String brands) {
  final Set<String> all = brands.split(',').toSet();
  return (String s) => s.length >= 12 && all.contains(s.substring(8, 12));
}

_Detector _jpeg2k(String sig) =>
    (String s) => s.length >= 24 && (s.startsWith('jP  ', 4) || s.startsWith('jP2 ', 4)) && s.startsWith(sig, 20);

int _u16le(String s, int i) => s.codeUnitAt(i) | s.codeUnitAt(i + 1) << 8;
int _u32le(String s, int i) => _u16le(s, i) | _u16le(s, i + 2) << 16;
int _u32be(String s, int i) =>
    s.codeUnitAt(i) << 24 | s.codeUnitAt(i + 1) << 16 | s.codeUnitAt(i + 2) << 8 | s.codeUnitAt(i + 3);

const String _ws = r'[\t\n\f\r ]';
bool _isWS(int c) => c == 9 || c == 10 || c == 12 || c == 13 || c == 32;

String _trimLeft(String s) {
  int i = 0;
  while (i < s.length && _isWS(s.codeUnitAt(i))) {
    i++;
  }
  return i == 0 ? s : s.substring(i);
}

/// Reads a text line by line.
class _Lines {
  _Lines(this.s);
  final String s;
  int i = 0;

  bool get isEmpty => i >= s.length;

  String next() {
    if (isEmpty) return '';
    int end = s.indexOf('\n', i);
    if (end < 0) end = s.length;
    String line = s.substring(i, end);
    if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
    i = end + 1;
    return line;
  }
}

// ---------------------------------------------------------------------------
// text
// ---------------------------------------------------------------------------

const String _bom = '\xEF\xBB\xBF';

/// `#!` scripts. A space in a path matches one or more blanks.
_Detector _shebang(String paths, {bool word = false}) {
  final RegExp re = RegExp(
    '^#!$_ws*(?:${paths.replaceAll(' ', '$_ws+')})'
    '${word ? '(?=$_ws|\$)' : ''}',
  );
  return (String s) => s.startsWith('#!') && re.hasMatch(_Lines(s).next());
}

/// An element name, its namespace or both, in the first 512 bytes.
_Detector _xml(String localName, [List<String> xmlns = const <String>['']]) => (String s) {
  final String raw = _cut(_trimLeft(s), 512);
  if (raw == '') return false;
  final int name = raw.indexOf(localName);
  return xmlns.any((String ns) {
    if (ns == '') return name > 0;
    final int at = raw.indexOf('xmlns$ns');
    return localName == '' ? at > 0 : name >= 0 && name < at;
  });
};

final RegExp _html = RegExp(
  '^(?:$_bom)?$_ws*<(?:!DOCTYPE HTML|HTML|HEAD|SCRIPT|IFRAME|H1|DIV|FONT|TABLE|A|STYLE|TITLE|B|BODY|BR|P|!--)(?:$_ws|>)',
  caseSensitive: false,
);
final RegExp _xmlHead = RegExp('^(?:$_bom)?$_ws*<\\?XML(?:$_ws|>)', caseSensitive: false);
final RegExp _xhtml = RegExp('<!DOCTYPE$_ws+HTML|<HTML$_ws+XMLNS=', caseSensitive: false);
final RegExp _phpPage = RegExp(r'^<\?(?:php|[\n\r ])[\s\S]', caseSensitive: false);
final _Detector _phpScript = _shebang('/usr/local/bin/php|/usr/bin/php|/usr/bin/env php|/usr/bin/env -S php');
final RegExp _controls = RegExp('[\x00-\x08\x0B\x0E-\x1A\x1C-\x1F]');

bool _text(String s) => _fromBom(s) != '' || !s.contains(_controls);

bool _svg(String s) {
  final _Scan b = _Scan(s)..skipWS();
  if (b.startsWith('<?xml')) {
    // with XML declaration
    bool more = true;
    while (more) {
      final String name;
      (name, _, more) = b.attribute();
      if (name == 'version') return s.indexOf('<svg', b.i) >= 0;
    }
    return false;
  }
  while (b.skipComment()) {}
  if (!b.startsWith('<svg')) return false;
  bool more = true;
  while (more) {
    final String name, value;
    (name, value, more) = b.attribute();
    if (name == 'xmlns' && value == 'http://www.w3.org/2000/svg') return true;
  }
  return false;
}

bool _srt(String s) {
  final _Lines lines = _Lines(s);
  if (lines.next() != '1') return false;
  final String line = lines.next();
  final RegExpMatch? m = line.length == 29 ? _srtTimes.firstMatch(line) : null;
  return m != null && m[1]!.compareTo(m[2]!) <= 0 && lines.next() != '';
}

const String _srtTime = r'((?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d,\d{3})';
final RegExp _srtTimes = RegExp('^$_srtTime --> $_srtTime\$');

final RegExp _mailHeader = RegExp(
  '^(?:[Mm]essage-[Ii][Dd]: |From: |To: |[Cc][Cc]: |Date: |Subject: |Received: |Relay-Version: |'
  '#! rnews|N#! rnews|Forward to|Pipe to|[Dd][Ee][Ll][Ii][Vv][Ee][Rr][Ee][Dd]-[Tt][Oo]: |'
  '[Rr][Ee][Tt][Uu][Rr][Nn]-[Pp][Aa][Tt][Hh]: |Content-Type: |Content-Transfer-Encoding: )',
);

bool _rfc822(String s) {
  final _Lines lines = _Lines(s);
  if (!_mailHeader.hasMatch(lines.next())) return false;
  for (int i = 0; i < 20; i++) {
    if (_mailHeader.hasMatch(lines.next())) return true;
  }
  return false;
}

bool _gedcom(String s) {
  String raw = s;
  for (final String bom in const <String>[_bom, '\xFE\xFF', '\xFF\xFE']) {
    if (s.startsWith(bom)) {
      raw = s.substring(bom.length);
      break;
    }
  }
  final _Lines lines = _Lines(_trimLeft(raw));
  if (lines.next() != '0 HEAD') return false;
  for (int i = 0; i < 10; i++) {
    if (lines.next() == '1 GEDC') return true;
  }
  return false;
}

/// The plain netpbm formats: the size is on the first line that is no comment.
_Detector _netpbm(String a, String b) => (String s) {
  if (!s.startsWith(a) && !s.startsWith(b)) return false;
  final _Lines lines = _Lines(s)..next();
  String line = '';
  for (int i = 0; i < 128; i++) {
    line = lines.next();
    if (line.startsWith('#')) continue;
    line = _trimLeft(line);
    if (lines.isEmpty || line != '') break;
  }
  final List<String> size = line.split(RegExp(_ws));
  final String height = size.skip(1).firstWhere((String p) => p != '', orElse: () => '');
  return (int.tryParse(size.first) ?? 0) > 0 && (int.tryParse(height) ?? 0) > 0;
};

bool _netpam(String s) {
  if (!s.startsWith('P7\n')) return false;
  final _Lines lines = _Lines(s);
  final Set<String> found = <String>{};
  for (int i = 0; i < 128; i++) {
    final String line = lines.next();
    if (line == '' || line.startsWith('#')) {
      if (lines.isEmpty) return false;
      continue;
    }
    if (line.startsWith('ENDHDR')) {
      return found.length == 4;
    }
    for (final String k in const <String>['WIDTH ', 'HEIGHT ', 'DEPTH ', 'MAXVAL ']) {
      if (line.startsWith(k)) found.add(k);
    }
  }
  return false;
}

/// CSV and TSV: at least two lines with the same number of fields.
_Detector _separated(String comma) => (String s) {
  final _Csv r = _Csv(s, comma);
  final int header = r.countFields();
  if (header < 2) return false;
  int lines = 1;
  while (true) {
    final int fields = r.countFields();
    if (fields == 0) break;
    if (fields != header) {
      // the last line can be cut by the read limit
      if (s.length >= readLimit && fields < header && r.isEmpty) break;
      return false;
    }
    if (++lines >= 10) return true;
  }
  return lines >= 2;
};

class _Csv {
  _Csv(this.s, this.comma);
  final String s;
  final String comma;
  int i = 0;

  bool get isEmpty => i >= s.length;

  /// The next line without its end, and whether a "\r\n" was cut.
  (String, bool) _readLine() {
    if (isEmpty) return ('', false);
    final int end = s.indexOf('\n', i);
    String line = s.substring(i, end < 0 ? s.length : end + 1);
    i += line.length;
    if (line.endsWith('\r')) {
      line = line.substring(0, line.length - 1);
    } else if (line.endsWith('\r\n')) {
      return (line.substring(0, line.length - 2), true);
    }
    return (line, false);
  }

  static bool _blank(String line) => line == '' || line == '\n';

  int countFields() {
    String line;
    bool cutShort;
    while (true) {
      if (isEmpty) return 0;
      (line, cutShort) = _readLine();
      if (_blank(line) || line.startsWith('#')) continue;
      break;
    }
    int fields = 0;
    while (true) {
      if (!line.startsWith('"')) {
        fields++;
        final int at = line.indexOf(comma);
        if (at < 0) return fields;
        line = line.substring(at + 1);
        continue;
      }
      line = line.substring(1);
      bool next = false;
      while (!next) {
        final int quote = line.indexOf('"');
        if (quote >= 0) {
          line = line.substring(quote + 1);
          if (line.startsWith('"')) {
            line = line.substring(1);
          } else if (line.startsWith(comma)) {
            line = line.substring(1);
            fields++;
            next = true;
          } else if (_blank(line)) {
            return fields + 1;
          }
        } else if (line != '' || cutShort) {
          (line, cutShort) = _readLine();
        } else {
          return fields + 1;
        }
      }
    }
  }
}

// ---------------------------------------------------------------------------
// markup attributes and charsets
// ---------------------------------------------------------------------------

/// Reads the attributes of HTML and XML tags like a browser does for charsets.
class _Scan {
  _Scan(this.s);
  final String s;
  int i = 0;

  int get peek => i < s.length ? s.codeUnitAt(i) : 0;
  int pop() => i < s.length ? s.codeUnitAt(i++) : 0;
  bool startsWith(String p) => s.startsWith(p, i);

  void skipWS() {
    while (i < s.length && _isWS(s.codeUnitAt(i))) {
      i++;
    }
  }

  bool skipComment() {
    if (!startsWith('<!--')) return false;
    final int end = s.indexOf('-->', i + 2);
    if (end < 0) return false;
    i = end + 3;
    return true;
  }

  /// The name and the value of the next attribute, and whether there are more.
  (String, String, bool) attribute() {
    while (_isWS(peek) || peek == 0x2f) {
      i++;
    }
    if (peek == 0x3e) return ('', '', false);
    final int start = i;
    int end = i;
    while (true) {
      final int c = pop();
      if (c == 0) return ('', '', false);
      if (c == 0x3d && end > start) {
        final (String value, bool more) = _value();
        return (s.substring(start, end), value, more);
      }
      if (_isWS(c)) {
        skipWS();
        if (peek != 0x3d) return (s.substring(start, end), '', true);
        i++;
        final (String value, bool more) = _value();
        return (s.substring(start, end), value, more);
      }
      if (c == 0x2f || c == 0x3e) return (s.substring(start, end), '', false);
      end++;
    }
  }

  (String, bool) _value() {
    skipWS();
    final int start = i;
    final int quote = pop();
    if (quote == 0 || quote == 0x3e) return ('', false);
    if (quote == 0x22 || quote == 0x27) {
      final int end = s.indexOf(String.fromCharCode(quote), i);
      if (end < 0) {
        i = s.length;
        return ('', false);
      }
      final String value = s.substring(i, end);
      i = end + 1;
      return (value, peek != 0 && peek != 0x3e);
    }
    while (true) {
      final int c = pop();
      if (c == 0) return ('', false);
      if (_isWS(c)) return (s.substring(start, i - 1), true);
      if (c == 0x3e) return (s.substring(start, i - 1), false);
    }
  }
}

String _fromBom(String s) {
  if (s.startsWith(_bom)) return 'utf-8';
  if (s.startsWith('\x00\x00\xFE\xFF')) return 'utf-32be';
  if (s.startsWith('\xFF\xFE\x00\x00')) return 'utf-32le';
  if (s.startsWith('\xFE\xFF')) return 'utf-16be';
  return s.startsWith('\xFF\xFE') ? 'utf-16le' : '';
}

String _fromPlain(String s) {
  if (s == '') return '';
  final String bom = _fromBom(s);
  if (bom != '') return bom;
  // the last rune can be cut
  int end = s.length;
  for (int i = end - 1; i >= 0 && i > s.length - 4; i--) {
    final int c = s.codeUnitAt(i);
    if (c < 0x80) break;
    if (c & 0xC0 != 0x80) {
      end = i;
      break;
    }
  }
  try {
    utf8.decode(s.substring(0, end).codeUnits);
    return 'utf-8';
  } on FormatException {
    // one of the old 8 bit charsets, or no text
  }
  if (s.contains(_notLatin)) return '';
  return s.contains('\x85') ? 'windows-1252' : 'iso-8859-1';
}

final RegExp _notLatin = RegExp('[\x00-\x06\x0E-\x1A\x1C-\x1F\x7F-\x84\x86-\x9F]');

String _fromXml(String s) {
  final int at = s.indexOf('<?xml');
  if (at >= 0) {
    final _Scan b = _Scan(s)..i = at + 5;
    bool more = true;
    while (more) {
      final String name, value;
      (name, value, more) = b.attribute();
      if (name.startsWith('encoding') && value != '') return value;
    }
  }
  return _fromPlain(s);
}

String _fromHtml(String s) {
  final String bom = _fromBom(s);
  if (bom != '') return bom;
  final String meta = _htmlMeta(s);
  return meta != '' ? meta : _fromPlain(s);
}

/// The charset of the `<meta>` tags before the body.
String _htmlMeta(String s) {
  final _Scan b = _Scan(s);
  while (true) {
    if (b.skipComment()) continue;
    if (s.length - b.i <= 5) return '';
    if (b.peek != 0x3c) {
      b.i++;
      continue;
    }
    final String tag = s.substring(b.i, b.i + 5).toUpperCase();
    if (tag == '<BODY') return '';
    if (tag != '<META') {
      b.i++;
      continue;
    }
    b.i += 5;
    final int c = b.pop();
    if (!_isWS(c) && c != 0x2f) return '';
    final Set<String> seen = <String>{};
    bool gotPragma = false;
    bool? needPragma;
    String charset = '';
    bool more = true;
    while (more) {
      String name;
      final String value;
      (name, value, more) = b.attribute();
      name = name.toLowerCase();
      if (!seen.add(name)) continue;
      switch (name) {
        case 'http-equiv':
          if (value.toUpperCase().startsWith('CONTENT-TYPE')) gotPragma = true;
        case 'content':
          charset = _metaCharset(value);
          if (charset != '') needPragma = true;
        case 'charset':
          charset = value;
          needPragma = false;
      }
    }
    if (needPragma == null || needPragma && !gotPragma) continue;
    return charset;
  }
}

final RegExp _charsetParam = RegExp(
  'charset$_ws*=$_ws*(?:"([^"]*)|\'([^\']*)|([^;\\t\\n\\f\\r ]+))',
);

String _metaCharset(String s) {
  final RegExpMatch? m = _charsetParam.firstMatch(s);
  return (m?[1] ?? m?[2] ?? m?[3] ?? '').trim();
}

// ---------------------------------------------------------------------------
// JSON
// ---------------------------------------------------------------------------

/// A JSON text, or the start of one, that has one of the [paths] with one of the
/// [values].
_Detector _json([List<String> paths = const <String>[], Set<String> values = const <String>{}, bool array = false]) =>
    (String s) {
      final String start = _trimLeft(s);
      if (!start.startsWith('{') && !(array && start.startsWith('['))) return false;
      final _Json p = _Json(s, paths, values);
      final int parsed = p.any(0, 0);
      if (!p.satisfied) return false;
      return s.length < readLimit ? parsed == s.length : p.inspected == s.length;
    };

bool _ndjson(String s) {
  int lines = 0, objects = 0;
  final _Lines all = _Lines(s);
  while (!all.isEmpty) {
    final String line = all.next();
    final _Json p = _Json(line, const <String>[], const <String>{});
    final int parsed = p.any(0, 0);
    if ((all.isEmpty ? p.inspected : parsed) != line.length) return false;
    final String start = _trimLeft(line);
    if (start.startsWith('{') || start.startsWith('[')) objects++;
    lines++;
  }
  return lines > 1 && objects > 0;
}

/// Checks JSON without building values. Every method returns the position after
/// the part that it read. An error is the position where the method started.
///
/// This follows the Go parser step by step: what it counts after an error inside
/// of a value decides if a cut text is still JSON.
class _Json {
  _Json(this.s, this.paths, this.values) : satisfied = paths.isEmpty;
  final String s;

  /// The keys of a path are joined with `/`. An array adds a `[`.
  final List<String> paths;
  final Set<String> values;
  bool satisfied;

  /// How many chars were read. (More than the text has after some errors.)
  int inspected = 0;
  final List<String> _path = <String>[];

  int _code(int i) => i < s.length ? s.codeUnitAt(i) : -1;

  int _space(int i) {
    while (_code(i) == 32 || _code(i) == 9 || _code(i) == 10 || _code(i) == 13) {
      i++;
      inspected++;
    }
    return i;
  }

  int any(int from, int level) {
    if (level > readLimit) return from;
    int i = _space(from);
    if (i >= s.length) return from;
    final int end;
    switch (s[i]) {
      case '"':
        inspected++;
        end = _string(++i);
      case '[':
        inspected++;
        end = _array(++i, level + 1);
      case '{':
        inspected++;
        end = _object(++i, level + 1);
      case 't':
        end = _const(i, 'true');
      case 'f':
        end = _const(i, 'false');
      case 'n':
        end = _const(i, 'null');
      default:
        end = _number(i);
    }
    return end == i ? i : _space(end);
  }

  int _const(int i, String word) {
    for (int k = 0; k < word.length; k++) {
      if (_code(i + k) != word.codeUnitAt(k)) return i;
      inspected++;
    }
    return i + word.length;
  }

  int _digits(int i) {
    while (_code(i) >= 0x30 && _code(i) <= 0x39) {
      i++;
      inspected++;
    }
    return i;
  }

  int _number(int from) {
    int i = from;
    bool skip(String chars) {
      if (i >= s.length || !chars.contains(s[i])) return false;
      i++;
      inspected++;
      return true;
    }

    skip('-');
    int digits = i;
    i = _digits(i);
    bool got = i > digits;
    skip('.');
    digits = i;
    i = _digits(i);
    got = got || i > digits;
    if (got && skip('eE')) {
      skip('+-');
      digits = i;
      i = _digits(i);
      got = i > digits;
    }
    return got ? i : from;
  }

  int _string(int from) {
    int i = from;
    while (i < s.length) {
      final int c = s.codeUnitAt(i++);
      inspected++;
      if (c == 0x22) return i;
      if (c != 0x5c) continue;
      if (i >= s.length || !'"\\/bfnrtu'.contains(s[i])) return from;
      final bool hex = s[i++] == 'u';
      inspected++;
      for (int k = 0; hex && k < 4 && i < s.length; k++, i++) {
        if (!'0123456789abcdefABCDEF'.contains(s[i])) return from;
        inspected++;
      }
    }
    return from;
  }

  void _push(String key) {
    if (paths.isNotEmpty) _path.add(key);
  }

  void _pop() {
    if (_path.isNotEmpty) _path.removeLast();
  }

  int _array(int from, int level) {
    _push('[');
    int i = from;
    while (i < s.length) {
      i = _space(i);
      if (i >= s.length) return from;
      if (s[i] == ']') {
        inspected++;
        _pop();
        return i + 1;
      }
      final int end = any(i, level);
      if (end == i || end >= s.length || s[end] != ',' && s[end] != ']') return from;
      inspected++;
      i = end + 1;
      if (s[end] == ']') return i;
    }
    return from;
  }

  int _object(int from, int level) {
    int i = from;
    while (i < s.length) {
      i = _space(i);
      if (i >= s.length) return from;
      if (s[i] == '}') {
        inspected++;
        return i + 1;
      }
      if (s[i] != '"') return from;
      inspected++;
      final int key = i + 1;
      i = _string(key);
      if (i == key) return from;
      _push(s.substring(key, i - 1));
      final bool wanted = !satisfied && paths.contains(_path.join('/'));
      i = _space(i);
      if (i >= s.length || s[i] != ':') return from;
      inspected++;
      i = _space(i + 1);
      if (i >= s.length) return from;
      final int end = any(i, level);
      if (end == i) return from;
      if (wanted && (values.isEmpty || values.contains(s.substring(i, end).trim()))) satisfied = true;
      if (end >= s.length || s[end] != ',' && s[end] != '}') return from;
      _pop();
      inspected++;
      i = end + 1;
      if (s[end] == '}') return i;
    }
    return from;
  }
}

// ---------------------------------------------------------------------------
// archives and binaries
// ---------------------------------------------------------------------------

bool _zip(String s) =>
    s.length > 3 && s.startsWith('PK') && '\x03\x05\x07'.contains(s[2]) && '\x04\x06\x08'.contains(s[3]);

/// The names of the first [max] zip entries that are in the read part.
Iterable<String> _zipNames(String s, int max) sync* {
  int i = 0;
  for (int k = 0; k < max; k++) {
    i = s.indexOf('PK\x03\x04', i);
    if (i < 0 || i + 0x1E > s.length) return;
    i += 0x1A;
    final int length = _u16le(s, i);
    i += 4;
    if (length == 0 || i + length > s.length) return;
    yield s.substring(i, i + length);
  }
}

_Detector _ooxml(String dir) => (String s) {
  bool first = true;
  for (final String name in _zipNames(s, 100)) {
    if (name.startsWith(dir)) return true;
    if (first &&
        name != '[Content_Types].xml' &&
        !const <String>['_rels/', 'docProps/', 'customXml/', '[trash]/'].any(name.startsWith)) {
      return false;
    }
    first = false;
  }
  return false;
};

bool _jar(String s) {
  if (s.length >= 0x1C) {
    final int at = 0x1C + _u16le(s, 0x1A) + 2;
    if (at + 2 <= s.length && _u16le(s, at) == 0xCAFE) return true;
  }
  return _zipNames(s, 1).any((String n) => n == 'META-INF/' || n == 'META-INF/MANIFEST.MF');
}

bool _apk(String s) {
  // the first entry of the Android tools is empty
  final int i = s.indexOf('PK\x03\x04');
  if (i >= 0 &&
      i + 30 <= s.length &&
      _u16le(s, i + 8) == 0 &&
      _u32le(s, i + 14) == 0 &&
      _u32le(s, i + 18) == 0 &&
      _u32le(s, i + 22) == 0 &&
      _u16le(s, i + 26) == 0 &&
      i + 30 + _u16le(s, i + 28) <= s.length) {
    return true;
  }
  return _zipNames(s, 100).any(
    const <String>{
      'AndroidManifest.xml', 'META-INF/com/android/build/gradle/app-metadata.properties', //
      'classes.dex', 'resources.arsc', 'res/drawable',
    }.contains,
  );
}

bool _tar(String s) {
  if (s.length < 512 || s.substring(0, 100).contains('/gpkg-1\x00')) return false;
  final String octal = s.substring(148, 156).replaceAll(RegExp(r'^[ \x00]+|[ \x00]+$'), '').split('\x00').first;
  if (!RegExp(r'^[0-7]+$').hasMatch(octal)) return false;
  final int want = int.parse(octal, radix: 8);
  int unsigned = 0, signed = 0;
  for (int i = 0; i < 512; i++) {
    final int c = i >= 148 && i < 156 ? 32 : s.codeUnitAt(i);
    unsigned += c;
    signed += c > 127 ? c - 256 : c;
  }
  return want == unsigned || want == signed;
}

bool _crx(String s) {
  if (s.length < 16 || !s.startsWith('Cr24')) return false;
  final int at = 16 + _u32le(s, 8) + _u32le(s, 12);
  return at <= s.length && _zip(s.substring(at));
}

bool _zstd(String s) {
  if (s.length < 4) return false;
  final int sig = _u32le(s, 0);
  return sig >= 0xFD2FB522 && sig <= 0xFD2FB528 || sig >= 0x184D2A50 && sig <= 0x184D2A5F;
}

bool _elf(String s, int type) =>
    s.length > 17 &&
    (s.codeUnitAt(16) == type && s.codeUnitAt(17) == 0 || s.codeUnitAt(16) == 0 && s.codeUnitAt(17) == type);

bool _fat(String s) => s.length >= 8 && _u32be(s, 0) == 0xCAFEBABE;

bool _macho(String s) {
  if (_fat(s) && s.codeUnitAt(7) < 0x14) return true;
  if (s.length < 4) return false;
  const Set<int> magic = <int>{0xFEEDFACE, 0xFEEDFACF};
  return magic.contains(_u32be(s, 0)) || magic.contains(_u32le(s, 0));
}

bool _dbf(String s) {
  if (s.length < 68) return false;
  final List<int> b = s.substring(0, 32).codeUnits;
  return b[2] != 0 &&
      b[2] <= 12 &&
      b[3] != 0 &&
      b[3] <= 31 &&
      b[12] + b[13] + b[30] + b[31] == 0 &&
      b[28] <= 1 &&
      const <int>{
        0x02, 0x03, 0x04, 0x05, 0x30, 0x31, 0x32, 0x42, 0x62, 0x7B, 0x82, //
        0x83, 0x87, 0x8A, 0x8B, 0x8E, 0xB3, 0xCB, 0xE5, 0xF5, 0xF4, 0xFB,
      }.contains(b[0]);
}

bool _pyc(String s) {
  if (s.length < 8) return false;
  final int n = _u32be(s, 0);
  if (n == 0x02099900 || n == 0x03099900) return true;
  if (n & 0xFFFF != 0x0d0a) return false;
  if (_pycMagic.contains(n >> 16)) return true;
  if (_u32le(s, 4) > 3) return false;
  return s[1] == '\x0d' || s[1] == '\x0e' || const <int>{240, 256, 336, 384, 416}.contains(_u16le(s, 0));
}

const Set<int> _pycMagic = <int>{
  0x892e, 0x0417, 0x994e, 0xfcc4, 0xfdc4, 0x87c6, 0x88c6, 0x2aeb, 0x2beb, //
  0x2ded, 0x2eed, 0x3bf2, 0x3cf2, 0x45f2, 0x59f2, 0x63f2, 0x6df2, 0x6ef2, //
  0x77f2, 0x81f2, 0x8bf2, 0x8cf2, 0x95f2, 0x9ff2, 0xa9f2, 0xb3f2, 0xb4f2, //
  0xc7f2, 0xd1f2, 0xd2f2, 0xdbf2, 0xe5f2, 0xeff2, 0xf9f2, 0x03f3, 0x04f3, //
  0x0af3, 0xb80b, 0xc20b, 0xcc0b, 0xd60b, 0xe00b, 0xea0b, 0xf40b, 0xf50b, //
  0xff0b, 0x090c, 0x130c, 0x1d0c, 0x1f0c, 0x270c, 0x3b0c, 0x450c, 0x4f0c, //
  0x580c, 0x620c, 0x6c0c, 0x760c, 0x800c, 0x8a0c, 0x940c, 0x9e0c, 0xb20c, //
  0xbc0c, 0xc60c, 0xd00c, 0xda0c, 0xe40c, 0xee0c, 0xf80c, 0x020d, 0x0c0d, //
  0x160d, 0x170d, 0x200d, 0x210d, 0x2a0d, 0x2b0d, 0x2c0d, 0x2d0d, 0x2f0d, //
  0x300d, 0x310d, 0x320d, 0x330d, 0x3e0d, 0x3f0d,
};

bool _pcap(String s) {
  if (s.length < 4) return false;
  const Set<int> magic = <int>{0xa1b2c3d4, 0xa1b23c4d};
  return magic.contains(_u32be(s, 0)) || magic.contains(_u32le(s, 0));
}

bool _marc(String s) =>
    s.length >= 24 &&
    s.startsWith('4500', 20) &&
    RegExp(r'^\d{5}').hasMatch(s) &&
    _cut(s, 2048).contains('\x1E');

bool _tzif(String s) =>
    s.length >= 44 && s.startsWith('TZif') && _u32be(s, 36) != 0 && '\x0023'.contains(s[4]);

bool _shp(String s) =>
    s.length >= 112 &&
    _u32be(s, 0) == 9994 &&
    s.startsWith('\x00' * 20, 4) &&
    _u32le(s, 28) == 1000 &&
    const <int>{0, 1, 3, 5, 8, 11, 13, 15, 18, 21, 23, 25, 28, 31}.contains(_u32le(s, 108));

bool _p7s(String s) =>
    s.startsWith('-----BEGIN PKCS7') ||
    s.length >= 20 &&
        s[0] == '\x30' &&
        s.codeUnitAt(1) >= 0x80 &&
        s.codeUnitAt(1) <= 0x84 &&
        s.startsWith('\x06\x09\x2A\x86\x48\x86\xF7\x0D\x01\x07', s.codeUnitAt(1) - 0x80 + 2);

bool _lotus(String s) {
  if (s.length <= 20) return false;
  final int version = _u32be(s, 0);
  if (version == 0x200) return s.codeUnitAt(6) != 0 && s.codeUnitAt(7) == 0;
  return version == 0x1a00 && s.codeUnitAt(20) > 0 && s.codeUnitAt(20) < 32;
}

bool _djvu(String s) =>
    s.length >= 12 && s.startsWith('AT&TFORM') && const <String>['DJVM', 'DJVU', 'DJVI', 'THUM'].any((String t) => s.startsWith(t, 12));

bool _frameMaker(String s) =>
    (s.startsWith('<MakerFile') || s.startsWith('<MakerDictionary') || _cut(s, 9).toUpperCase() == '<BOOKFILE') &&
    _cut(s, 512).contains('\x00');

// ---------------------------------------------------------------------------
// fonts, images, audio and video
// ---------------------------------------------------------------------------

const Set<String> _sfntTables = <String>{
  'acnt', 'ankr', 'avar', 'bdat', 'bhed', 'bloc', 'bsln', 'cmap', 'cvar', //
  'cvt ', 'EBSC', 'fdsc', 'feat', 'fmtx', 'fond', 'fpgm', 'fvar', 'gasp', //
  'gcid', 'glyf', 'gvar', 'hdmx', 'head', 'hhea', 'hmtx', 'hvgl', 'hvpm', //
  'just', 'kern', 'kerx', 'lcar', 'loca', 'ltag', 'maxp', 'meta', 'mort', //
  'morx', 'name', 'opbd', 'OS/2', 'GSUB', 'GPOS', 'BASE', 'JSTF', 'GDEF', //
  'MATH', 'CBDT', 'CBLC', 'CFF ', 'CFF2', 'COLR', 'CPAL', 'DSIG', 'EBDT', //
  'EBLC', 'HVAR', 'LTSH', 'MERG', 'MVAR', 'PCLT', 'post', 'prep', 'sbix', //
  'STAT', 'SVG ', 'VDMX', 'vhea', 'vmtx', 'VORG', 'VVAR',
};

bool _apng(String s) {
  int i = 8;
  for (int k = 0; k < 32 && i + 8 <= s.length; k++) {
    if (s.startsWith('acTL', i + 4)) return true;
    if (s.startsWith('IDAT', i + 4)) return false;
    i += _u32be(s, i) + 12;
  }
  return false;
}

bool _eot(String s) =>
    s.length > 35 &&
    s.startsWith('LP', 34) &&
    const <String>['\x02\x00\x01', '\x01\x00\x00', '\x02\x00\x02'].any((String v) => s.startsWith(v, 8));

bool _quickTime(String s) {
  if (s.length < 12) return false;
  if (s.startsWith('ftypqt  ', 4) || s.startsWith('ftypmoov', 4)) return s[0] == '\x00';
  return RegExp('^(?:moov|mdat|free|skip|pnot)\x00').hasMatch(s.substring(4)) || s.startsWith('\x00\x00\x00\x08wide');
}

_Detector _matroska(String type) => (String s) {
  if (!s.startsWith('\x1A\x45\xDF\xA3')) return false;
  final int i = s.indexOf('\x42\x82');
  if (i <= 0 || s.length <= i + 2) return false;
  final int v = s.codeUnitAt(i + 2);
  int width = 1;
  for (int mask = 128; width < 8 && v & mask == 0; mask >>= 1) {
    width++;
  }
  return s.startsWith(type, min(i + 2 + width, s.length));
};

bool _id3(String s) =>
    s.length >= 10 &&
    s.startsWith('ID3') &&
    s.codeUnitAt(3) >= 2 &&
    s.codeUnitAt(3) <= 4 &&
    s.codeUnitAt(4) == 0 &&
    s.codeUnitAt(5) & 15 == 0 &&
    s.substring(6, 10).codeUnits.every((int c) => c < 0x80) &&
    s.substring(6, 10) != '\x00\x00\x00\x00';

bool _mp3(String s) {
  if (s.length < 3) return false;
  if (_id3(s)) return true;
  final int head = (s.codeUnitAt(0) << 8 | s.codeUnitAt(1)) & 0xFFFE;
  if (const <int>{0xFFFA, 0xFFF2, 0xFFE2, 0xFFFC, 0xFFF4}.contains(head)) return true;
  if (s.startsWith('MO3') || s.startsWith('\x00\x00\x01\x40\x00\x00\x00\x03\x00\x00')) return false;
  // search a layer III frame that is followed by other frames
  final int limit = min(s.length, 2052) - 4;
  for (int i = s.indexOf('\xFF'); i >= 0 && i < limit; i = s.indexOf('\xFF', i + 1)) {
    if (!_mp3Valid(s, i)) continue;
    final int size = _mp3Size(s, i);
    if (size > _mp3Padding(s, i) && i + size <= s.length && _mp3Frames(s, i) || i == 0 && size == s.length) return true;
  }
  return false;
}

bool _mp3Frames(String s, int first) {
  int i = first + _mp3Size(s, first);
  for (int n = 0; n < 10; n++) {
    if (i + 4 > s.length) return n >= 2;
    if (!_mp3Valid(s, i) ||
        (s.codeUnitAt(first + 1) ^ s.codeUnitAt(i + 1)) & 0xFE != 0 ||
        (s.codeUnitAt(first + 2) ^ s.codeUnitAt(i + 2)) & 0x0C != 0) {
      return false;
    }
    i += _mp3Size(s, i);
  }
  return true;
}

bool _mp3Valid(String s, int i) {
  final int b = s.codeUnitAt(i + 1), c = s.codeUnitAt(i + 2);
  return s.codeUnitAt(i) == 0xff &&
      (b & 0xF0 == 0xf0 || b & 0xFE == 0xe2) &&
      b >> 1 & 3 == 1 &&
      c >> 4 != 15 &&
      c >> 4 != 0 &&
      c >> 2 & 3 != 3 &&
      s.codeUnitAt(i + 3) & 3 != 2;
}

int _mp3Padding(String s, int i) => s.codeUnitAt(i + 2) >> 1 & 1;

/// The length of the frame with its padding.
int _mp3Size(String s, int i) {
  final int b = s.codeUnitAt(i + 1), c = s.codeUnitAt(i + 2);
  final bool mpeg1 = b & 8 != 0;
  final int rate = (mpeg1
      ? const <int>[0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
      : const <int>[0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])[c >> 4];
  int hz = const <int>[44100, 48000, 32000][c >> 2 & 3];
  if (!mpeg1) hz >>= 1;
  if (b & 0x10 == 0) hz >>= 1;
  final int samples = b & 14 == 2 ? 576 : 1152;
  return samples * rate * 125 ~/ hz + _mp3Padding(s, i);
}

// ---------------------------------------------------------------------------
// the tree
// ---------------------------------------------------------------------------

MIME _m(String mime, String ext, _Detector detector, [List<MIME> children = const <MIME>[], List<String> aliases = const <String>[]]) =>
    MIME._(mime, ext, detector, children, aliases);

/// Short text for `application/vnd.oasis.opendocument.` types.
MIME _od(String kind, String ext, [List<MIME> children = const <MIME>[]]) {
  final String mime = 'application/vnd.oasis.opendocument.$kind';
  return _m(mime, ext, _at(30, 'mimetype$mime'), children, <String>[mime.replaceFirst('/vnd', '/x-vnd')]);
}

const List<String> _none = <String>[];
const List<MIME> _leaf = <MIME>[];

// Keep it lazy (a top level final): the tree is built by the first detection.
final MIME _root = _m('application/octet-stream', '', (String s) => true, <MIME>[
  _m('image/x-xpixmap', '.xpm', _pre('/* XPM */')),
  _m('application/x-7z-compressed', '.7z', _pre('7z\xBC\xAF\x27\x1C')),
  _m(
    'application/zip',
    '.zip',
    _zip,
    <MIME>[
      _m('application/vnd.openxmlformats-officedocument.wordprocessingml.document', '.docx', _ooxml('word/')),
      _m('application/vnd.openxmlformats-officedocument.presentationml.presentation', '.pptx', _ooxml('ppt/')),
      _m('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', '.xlsx', _ooxml('xl/')),
      _m('application/epub+zip', '.epub', _at(30, 'mimetypeapplication/epub+zip')),
      _m('application/vnd.android.package-archive', '.apk', _apk),
      _m('application/java-archive', '.jar', _jar, _leaf, <String>[
        'application/jar', 'application/jar-archive', 'application/x-java-archive', //
      ]),
      _od('text', '.odt', <MIME>[_od('text-template', '.ott')]),
      _od('spreadsheet', '.ods', <MIME>[_od('spreadsheet-template', '.ots')]),
      _od('presentation', '.odp', <MIME>[_od('presentation-template', '.otp')]),
      _od('graphics', '.odg', <MIME>[_od('graphics-template', '.otg')]),
      _od('formula', '.odf'),
      _od('chart', '.odc'),
      _m('application/vnd.sun.xml.calc', '.sxc', _at(30, 'mimetypeapplication/vnd.sun.xml.calc')),
      _m('application/vnd.google-earth.kmz', '.kmz', (String s) => _zipNames(s, 100).contains('doc.kml')),
      _m('application/vnd.ms-visio.drawing.main+xml', '.vsdx', _ooxml('visio/')),
    ],
    <String>['application/x-zip', 'application/x-zip-compressed'],
  ),
  _m('application/pdf', '.pdf', (String s) => _cut(s, 1024).contains('%PDF-'), _leaf, <String>['application/x-pdf']),
  _m('application/vnd.fdf', '.fdf', _pre('%FDF')),
  _m('application/x-ole-storage', '', _pre('\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1'), <MIME>[
    _m('application/x-ms-installer', '.msi', isMsi, _leaf, <String>['application/x-windows-installer', 'application/x-msi']),
    _m('application/vnd.ms-outlook', '.msg', isMsg),
    _m('application/vnd.ms-excel', '.xls', isXls, _leaf, <String>['application/msexcel']),
    _m('application/vnd.ms-publisher', '.pub', isPub),
    _m('application/vnd.ms-powerpoint', '.ppt', isPpt, _leaf, <String>['application/mspowerpoint']),
    _m('application/msword', '.doc', isDoc, _leaf, <String>['application/vnd.ms-word']),
  ]),
  _m('application/postscript', '.ps', _pre('%!PS-Adobe-')),
  _m('image/vnd.adobe.photoshop', '.psd', _pre('8BPS'), _leaf, <String>['image/x-psd', 'application/photoshop']),
  _m('application/pkcs7-signature', '.p7s', _p7s),
  _m(
    'application/ogg',
    '.ogg',
    _pre('OggS\x00'),
    <MIME>[
      _m(
        'audio/ogg',
        '.oga',
        (String s) =>
            s.length >= 37 &&
            const <String>['\x7fFLAC', '\x01vorbis', 'OpusHead', 'Speex   '].any((String t) => s.startsWith(t, 28)),
      ),
      _m(
        'video/ogg',
        '.ogv',
        (String s) =>
            s.length >= 37 &&
            const <String>['\x80theora', 'fishead\x00', '\x01video\x00\x00\x00'].any((String t) => s.startsWith(t, 28)),
      ),
    ],
    <String>['application/x-ogg'],
  ),
  _m('image/png', '.png', _pre('\x89PNG\r\n\x1A\n'), <MIME>[
    _m('image/apng', '.apng', _apng, _leaf, <String>['image/vnd.mozilla.apng']),
  ]),
  _m('image/jpeg', '.jpg', _pre('\xFF\xD8\xFF')),
  _m('image/jxl', '.jxl', _any(<String>['\xFF\x0A', '\x00\x00\x00\x0cJXL \r\n\x87\n'])),
  _m('image/jp2', '.jp2', _jpeg2k('jp2 ')),
  _m('image/jpx', '.jpf', _jpeg2k('jpx ')),
  _m('image/jpm', '.jpm', _jpeg2k('jpm '), _leaf, <String>['video/jpm']),
  _m('image/jxs', '.jxs', _pre('\x00\x00\x00\x0CJXS \r\n\x87\n')),
  _m('image/gif', '.gif', _any(<String>['GIF87a', 'GIF89a'])),
  _m('image/webp', '.webp', _iff('RIFF', 'WEBP')),
  _m('application/vnd.microsoft.portable-executable', '.exe', _pre('MZ')),
  _m('application/x-elf', '', _pre('\x7FELF'), <MIME>[
    _m('application/x-object', '', (String s) => _elf(s, 1)),
    _m('application/x-executable', '', (String s) => _elf(s, 2)),
    _m('application/x-sharedlib', '.so', (String s) => _elf(s, 3)),
    _m('application/x-coredump', '', (String s) => _elf(s, 4)),
  ]),
  _m(
    'application/x-archive',
    '.a',
    _pre('!<arch>'),
    <MIME>[_m('application/vnd.debian.binary-package', '.deb', _at(8, 'debian-binary'))],
    <String>['application/x-unix-archive'],
  ),
  _m('application/x-tar', '.tar', _tar),
  _m('application/x-xar', '.xar', _pre('xar!')),
  _m('application/x-bzip2', '.bz2', _pre('BZh')),
  _m('application/fits', '.fits', _pre('SIMPLE  =                    T'), _leaf, <String>['image/fits']),
  _m('image/tiff', '.tiff', _any(<String>['II*\x00', 'MM\x00*'])),
  _m(
    'image/bmp',
    '.bmp',
    (String s) =>
        s.length >= 18 &&
        s.startsWith('BM') &&
        const <int>{48, 24, 16, 64, 52, 56, 40, 124, 108}.contains(_u32le(s, 14)),
    _leaf,
    <String>['image/x-bmp', 'image/x-ms-bmp'],
  ),
  _m('application/vnd.lotus-1-2-3', '.123', _lotus),
  _m('image/x-icon', '.ico', _any(<String>['\x00\x00\x01\x00', '\x00\x00\x02\x00'])),
  _m('audio/flac', '.flac', _pre('fLaC\x00\x00\x00\x22')),
  _m('audio/midi', '.midi', _pre('MThd'), _leaf, <String>['audio/mid', 'audio/sp-midi', 'audio/x-mid', 'audio/x-midi']),
  _m('audio/ape', '.ape', _pre('MAC \x96\x0F\x00\x00\x34\x00\x00\x00\x18\x00\x00\x00\x90\xE3')),
  _m('audio/musepack', '.mpc', _pre('MPCK')),
  _m('audio/amr', '.amr', _pre('#!AMR'), _leaf, <String>['audio/amr-nb']),
  _m('audio/wav', '.wav', _iff('RIFF', 'WAVE'), _leaf, <String>['audio/x-wav', 'audio/vnd.wave', 'audio/wave']),
  _m('audio/aiff', '.aiff', _iff('FORM', 'AIFF'), _leaf, <String>['audio/x-aiff']),
  _m('audio/basic', '.au', _pre('.snd')),
  _m(
    'video/mpeg',
    '.mpeg',
    (String s) =>
        s.length > 3 && s.startsWith('\x00\x00\x01') && s.codeUnitAt(3) >= 0xB0 && s.codeUnitAt(3) <= 0xBF,
  ),
  _m('video/quicktime', '.mov', _quickTime),
  _m('video/mp4', '.mp4', (String s) => s.length >= 12 && s[0] == '\x00' && s.startsWith('ftyp', 4), <MIME>[
    _m('image/avif', '.avif', _ftyp('avif,avis')),
    _m('video/3gpp', '.3gp', _ftyp('3gp1,3gp2,3gp3,3gp4,3gp5,3gp6,3gp7,3gs7,3ge6,3ge7,3gg6'), _leaf, <String>[
      'video/3gp', 'audio/3gpp', //
    ]),
    _m('video/3gpp2', '.3g2', _ftyp('3g24,3g25,3g26,3g2a,3g2b,3g2c,KDDI'), _leaf, <String>['video/3g2', 'audio/3gpp2']),
    _m('audio/mp4', '.mp4', _ftyp('F4A ,F4B ,M4B ,M4P ,MSNV,NDAS'), _leaf, <String>['audio/x-mp4a']),
    _m('video/quicktime', '.mqv', _ftyp('mqt ')),
    _m('audio/x-m4a', '.m4a', _ftyp('M4A ')),
    _m('video/x-m4v', '.m4v', _ftyp('M4V ,M4VH,M4VP')),
    _m('image/heic', '.heic', _ftyp('heic,heix')),
    _m('image/heic-sequence', '.heic', _ftyp('hevc,hevx')),
    _m('image/heif', '.heif', _ftyp('mif1,heim,heis,avic')),
    _m('image/heif-sequence', '.heif', _ftyp('msf1,hevm,hevs,avcs')),
    _m('video/mj2', '.mj2', _ftyp('mj2s,mjp2,MFSM,MGSV')),
    _m(
      'video/vnd.dvb.file',
      '.dvb',
      _ftyp(
        'dby1,dsms,dts1,dts2,dts3,dxo ,dmb1,dmpf,drc1,dv1a,dv1b,dv2a,dv2b,dv3a,dv3b,dvr1,dvt1,emsg',
      ),
    ),
  ]),
  _m('video/webm', '.webm', _matroska('webm'), _leaf, <String>['audio/webm']),
  _m(
    'video/x-msvideo',
    '.avi',
    (String s) => s.length > 16 && s.startsWith('RIFF') && s.startsWith('AVI LIST', 8),
    _leaf,
    <String>['video/avi', 'video/msvideo'],
  ),
  _m('video/x-flv', '.flv', _pre('FLV\x01')),
  _m('video/matroska', '.mkv', _matroska('matroska'), _leaf, <String>['video/x-matroska']),
  _m(
    'video/x-ms-asf',
    '.asf',
    _pre('\x30\x26\xB2\x75\x8E\x66\xCF\x11\xA6\xD9\x00\xAA\x00\x62\xCE\x6C'),
    _leaf,
    <String>['video/asf', 'video/x-ms-wmv'],
  ),
  _m(
    'audio/aac',
    '.aac',
    (String s) => s.length > 1 && s[0] == '\xFF' && (s[1] == '\xF1' || s[1] == '\xF9'),
  ),
  _m('audio/x-unknown', '.voc', _pre('Creative Voice File')),
  _m('application/vnd.apple.mpegurl', '.m3u', _any(<String>['#EXTM3U\n', '#EXTM3U\r\n']), _leaf, <String>[
    'audio/mpegurl', 'application/x-mpegurl', //
  ]),
  _m('application/vnd.rn-realmedia-vbr', '.rmvb', _pre('.RMF')),
  _m('application/gzip', '.gz', _pre('\x1f\x8b'), _leaf, <String>[
    'application/x-gzip', 'application/x-gunzip', 'application/gzipped', //
    'application/gzip-compressed', 'application/x-gzip-compressed', 'gzip/document',
  ]),
  _m('application/x-java-applet', '.class', (String s) => _fat(s) && s.codeUnitAt(7) > 30),
  _m('application/x-shockwave-flash', '.swf', _any(<String>['CWS', 'FWS', 'ZWS'])),
  _m('application/x-chrome-extension', '.crx', _crx),
  _m(
    'font/ttf',
    '.ttf',
    (String s) =>
        s.length >= 16 && s.startsWith('\x00\x01\x00\x00') && _sfntTables.contains(s.substring(12, 16)),
    _leaf,
    <String>['font/sfnt', 'application/x-font-ttf', 'application/font-sfnt'],
  ),
  _m('font/woff', '.woff', _pre('wOFF')),
  _m('font/woff2', '.woff2', _pre('wOF2')),
  _m(
    'font/otf',
    '.otf',
    (String s) => s.length > 48 && s.startsWith('OTTO\x00') && s.substring(12, 48).contains('CFF '),
  ),
  _m('font/collection', '.ttc', _any(<String>['ttcf\x00\x01\x00\x00', 'ttcf\x00\x02\x00\x00'])),
  _m('application/vnd.ms-fontobject', '.eot', _eot),
  _m('application/wasm', '.wasm', _pre('\x00asm')),
  _m('application/vnd.shx', '.shx', _pre('\x00\x00\x27\x0A'), <MIME>[_m('application/vnd.shp', '.shp', _shp)]),
  _m('application/x-dbf', '.dbf', _dbf),
  _m('application/dicom', '.dcm', _at(128, 'DICM')),
  _m('application/vnd.rar', '.rar', _any(<String>['Rar!\x1A\x07\x00', 'Rar!\x1A\x07\x01\x00']), _leaf, <String>[
    'application/x-rar-compressed', 'application/x-rar', //
  ]),
  _m('image/vnd.djvu', '.djvu', _djvu),
  _m('application/x-mobipocket-ebook', '.mobi', _at(60, 'BOOKMOBI')),
  _m('application/x-ms-reader', '.lit', _pre('ITOLITLS')),
  _m('image/bpg', '.bpg', _pre('BPG\xFB')),
  _m('application/cbor', '.cbor', _pre('\xD9\xD9\xF7')),
  _m('application/vnd.sqlite3', '.sqlite', _pre('SQLite format 3\x00'), _leaf, <String>['application/x-sqlite3']),
  _m(
    'image/vnd.dwg',
    '.dwg',
    _re(RegExp(r'^AC(?:1\.[45]0|2\.10|10(?:0[23469]|1[2458]|2[14]|32))')),
    _leaf,
    <String>[
      'image/x-dwg', 'application/acad', 'application/x-acad', 'application/autocad_dwg', 'application/dwg', //
      'application/x-dwg', 'application/x-autocad', 'drawing/dwg',
    ],
  ),
  _m('application/vnd.nintendo.snes.rom', '.nes', _pre('NES\x1A')),
  _m('application/x-ms-shortcut', '.lnk', _pre('L\x00\x00\x00\x01\x14\x02\x00')),
  _m('application/x-mach-binary', '.macho', _macho),
  _m('audio/qcelp', '.qcp', _iff('RIFF', 'QLCM')),
  _m('image/x-icns', '.icns', _pre('icns')),
  _m('image/vnd.radiance', '.hdr', _pre('#?RADIANCE\n')),
  _m('application/marc', '.mrc', _marc),
  _m('application/x-msaccess', '.mdb', _at(4, 'Standard Jet DB')),
  _m('application/x-msaccess', '.accdb', _at(4, 'Standard ACE DB')),
  _m('application/zstd', '.zst', _zstd),
  _m('application/vnd.ms-cab-compressed', '.cab', _pre('MSCF\x00\x00\x00\x00')),
  _m('application/x-rpm', '.rpm', _any(<String>['\xed\xab\xee\xdb', 'drpm'])),
  _m('application/x-xz', '.xz', _pre('\xFD7zXZ\x00')),
  _m('application/lzip', '.lz', _pre('LZIP'), _leaf, <String>['application/x-lzip']),
  _m('application/x-bittorrent', '.torrent', _pre('d8:announce')),
  _m(
    'application/x-cpio',
    '.cpio',
    (String s) => s.length >= 6 && (_u16le(s, 0) == 0x71c7 || RegExp('^07070[127]').hasMatch(s)),
  ),
  _m('application/tzif', '', _tzif),
  _m('image/x-xcf', '.xcf', _pre('gimp xcf')),
  _m('image/x-gimp-pat', '.pat', _at(20, 'GPAT')),
  _m('image/x-gimp-gbr', '.gbr', _at(20, 'GIMP')),
  _m('model/gltf-binary', '.glb', _any(<String>['glTF\x02\x00\x00\x00', 'glTF\x01\x00\x00\x00'])),
  _m(
    'application/x-installshield',
    '.cab',
    (String s) => s.length > 7 && s.startsWith('ISc(') && s[6] == '\x00' && '\x01\x02\x04'.contains(s[7]),
  ),
  _m('image/jxr', '.jxr', _pre('II\xBC\x01'), _leaf, <String>['image/vnd.ms-photo']),
  _m('application/vnd.apache.parquet', '.parquet', _pre('PAR1'), _leaf, <String>['application/x-parquet']),
  _m('application/onenote', '.one', _pre('\xe4\x52\x5c\x7b\x8c\xd8\xa7\x4d\xae\xb1\x53\x78\xd0\x29\x96\xd3')),
  _m('application/vnd.ms-htmlhelp', '.chm', _pre('ITSF\x03\x00\x00\x00\x60\x00\x00\x00')),
  _m(
    'application/vnd.wordperfect',
    '.wpd',
    (String s) => s.length >= 10 && s.startsWith('\xffWPC') && s[8] == '\x01' && s[9] == '\x0a',
  ),
  _m('image/vnd.dxf', '.dxf', _re(RegExp(r'^(?:  )?0(?:\nSECTION\n|\r\nSECTION\r\n)'))),
  _m(
    'application/grib',
    '.grb',
    (String s) => s.length > 7 && s.startsWith('GRIB') && (s[7] == '\x01' || s[7] == '\x02'),
  ),
  _m(
    'application/zlib',
    '',
    (String s) =>
        s.length > 1 && s[0] == 'x' && (s.codeUnitAt(0) << 8 | s.codeUnitAt(1)) % 31 == 0 && !_text(s),
  ),
  _m('application/x-os2-inf', '.inf', _pre('HSP\x01\x9b\x00')),
  _m('application/x-os2-hlp', '.hlp', _pre('HSP\x10\x9b\x00')),
  _m('application/vnd.framemaker', '.fm', _frameMaker),
  _m(
    'application/bufr',
    '.bufr',
    (String s) => s.length > 7 && s.startsWith('BUFR') && (s[7] == '\x03' || s[7] == '\x04'),
  ),
  _m('application/x-bytecode.python', '.pyc', _pyc),
  _m('application/vnd.tcpdump.pcap', '.pcap', _pcap),
  // MP3 is late because it does a linear search in the input. That means
  // containers that embed an MP3, for example: an mp4 file, or a zip without
  // compression, would pass as MP3s.
  _m('audio/mpeg', '.mp3', _mp3, _leaf, <String>['audio/x-mpeg', 'audio/mp3']),
  // Keep text last because it is the slowest check.
  _m('text/plain', '.txt', _text, <MIME>[
    _m('image/svg+xml', '.svg', _svg),
    _m('text/html', '.html', _re(_html)),
    _m(
      'text/xml',
      '.xml',
      _re(_xmlHead),
      <MIME>[
        _m('application/rss+xml', '.rss', _xml('<rss'), _leaf, <String>['text/rss']),
        _m('application/atom+xml', '.atom', _xml('<feed', <String>['="http://www.w3.org/2005/Atom"'])),
        _m('model/x3d+xml', '.x3d', _xml('<X3D', <String>[':xsd="http://www.w3.org/2001/XMLSchema-instance"'])),
        _m(
          'application/vnd.google-earth.kml+xml',
          '.kml',
          _xml('<kml', <String>[
            '="http://www.opengis.net/kml/2.2"', '="http://earth.google.com/kml/2.0"', //
            '="http://earth.google.com/kml/2.1"', '="http://earth.google.com/kml/2.2"',
          ]),
        ),
        _m('application/x-xliff+xml', '.xlf', _xml('<xliff', <String>['="urn:oasis:names:tc:xliff:document:1.2"'])),
        _m(
          'model/vnd.collada+xml',
          '.dae',
          _xml('<COLLADA', <String>['="http://www.collada.org/2005/11/COLLADASchema"']),
        ),
        _m(
          'application/gml+xml',
          '.gml',
          _xml('', <String>[
            ':gml="http://www.opengis.net/gml"', ':gml="http://www.opengis.net/gml/3.2"', //
            ':gml="http://www.opengis.net/gml/3.3/exr"',
          ]),
        ),
        _m('application/gpx+xml', '.gpx', _xml('<gpx', <String>['="http://www.topografix.com/GPX/1/1"'])),
        _m(
          'application/vnd.garmin.tcx+xml',
          '.tcx',
          _xml('<TrainingCenterDatabase', <String>['="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"']),
        ),
        _m('application/x-amf', '.amf', _xml('<amf')),
        _m(
          'application/vnd.ms-package.3dmanufacturing-3dmodel+xml',
          '.3mf',
          _xml('<model', <String>['="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"']),
        ),
        _m('application/vnd.adobe.xfdf', '.xfdf', _xml('<xfdf', <String>['="http://ns.adobe.com/xfdf/"'])),
        _m('application/owl+xml', '.owl', _xml('<Ontology', <String>['="http://www.w3.org/2002/07/owl#"'])),
        _m('application/xhtml+xml', '.html', (String s) => _cut(s, 1024).contains(_xhtml)),
        _m('application/vnd.cyclonedx+xml', '.xml', _xml('<bom', <String>['="http://cyclonedx.org/schema/bom/'])),
      ],
      <String>['application/xml'],
    ),
    _m('text/x-php', '.php', (String s) => _phpPage.hasMatch(s) || _phpScript(s)),
    _m(
      'text/javascript',
      '.js',
      _shebang('/bin/node|/usr/bin/node|/usr/bin/env node|/usr/bin/env -S node'),
      _leaf,
      <String>['application/x-javascript', 'application/javascript'],
    ),
    _m(
      'text/x-lua',
      '.lua',
      _shebang('/usr/bin/lua|/usr/local/bin/lua|/usr/bin/env lua|/usr/bin/env -S lua', word: true),
    ),
    _m('text/x-perl', '.pl', _shebang('/usr/bin/perl|/usr/bin/env perl|/usr/bin/env -S perl', word: true)),
    _m(
      'text/x-python',
      '.py',
      _shebang('/usr/bin/python|/usr/local/bin/python|/usr/bin/env python|/usr/bin/env -S python'),
      _leaf,
      <String>['text/x-script.python', 'application/x-python'],
    ),
    _m(
      'text/x-ruby',
      '.rb',
      _shebang('/usr/bin/ruby|/usr/local/bin/ruby|/usr/bin/env ruby|/usr/bin/env -S ruby'),
      _leaf,
      <String>['application/x-ruby'],
    ),
    _m('application/json', '.json', _json(_none, const <String>{}, true), <MIME>[
      _m(
        'application/geo+json',
        '.geojson',
        _json(<String>['type'], const <String>{
          '"Feature"', '"FeatureCollection"', '"Point"', '"LineString"', '"Polygon"', '"MultiPoint"', //
          '"MultiLineString"', '"MultiPolygon"', '"GeometryCollection"',
        }),
      ),
      _m('application/json', '.har', _json(<String>['log/version', 'log/creator', 'log/entries'])),
      _m('model/gltf+json', '.gltf', _json(<String>['asset/version'], const <String>{'"1.0"', '"2.0"'})),
      _m('application/vnd.cyclonedx+json', '.json', _json(<String>['bomFormat'], const <String>{'"CycloneDX"'})),
    ]),
    _m('application/x-ndjson', '.ndjson', _ndjson),
    _m('text/rtf', '.rtf', _pre(r'{\rtf'), _leaf, <String>['application/rtf']),
    _m('application/x-subrip', '.srt', _srt, _leaf, <String>['application/x-srt', 'text/x-srt']),
    _m(
      'text/x-tcl',
      '.tcl',
      _shebang(
        '/usr/bin/tcl|/usr/local/bin/tcl|/usr/bin/env tcl|/usr/bin/env -S tcl|'
        '/usr/bin/wish|/usr/local/bin/wish|/usr/bin/env wish|/usr/bin/env -S wish',
      ),
      _leaf,
      <String>['application/x-tcl'],
    ),
    _m('text/csv', '.csv', _separated(',')),
    _m('text/tab-separated-values', '.tsv', _separated('\t')),
    _m('text/vcard', '.vcf', _re(RegExp(r'^BEGIN:VCARD\r?\n[\s\S]', caseSensitive: false))),
    _m('text/calendar', '.ics', _re(RegExp(r'^BEGIN:VCALENDAR\r?\n[\s\S]', caseSensitive: false))),
    _m('application/warc', '.warc', _any(<String>['WARC/1.0', 'WARC/1.1'])),
    _m('text/vtt', '.vtt', _re(RegExp('^(?:$_bom)?WEBVTT(?:[\n\r \t]|\$)'))),
    _m(
      'text/x-shellscript',
      '.sh',
      _shebang(
        '/bin/sh|/bin/(?:ba|c|da|k|tc|z)sh|/usr/local/bin/(?:ba|c|da|k|tc|z)sh|'
        '/usr/bin/env (?:ba|c|da|k|tc|z)sh|/usr/bin/env -S (?:ba|c|da|k|tc|z)sh',
        word: true,
      ),
      _leaf,
      <String>['text/x-sh', 'application/x-shellscript', 'application/x-sh'],
    ),
    _m('image/x-portable-bitmap', '.pbm', _netpbm('P1\n', 'P4\n')),
    _m('image/x-portable-graymap', '.pgm', _netpbm('P2\n', 'P5\n')),
    _m('image/x-portable-pixmap', '.ppm', _netpbm('P3\n', 'P6\n')),
    _m('image/x-portable-arbitrarymap', '.pam', _netpam),
    _m('message/rfc822', '.eml', _rfc822),
    _m('text/vnd.familysearch.gedcom', '.ged', _gedcom),
  ]),
]);
