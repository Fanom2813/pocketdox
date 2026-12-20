// Ported from: tools/picker/excerpt_modifier.go
//
// Difference: Go builds the whole HTML5 document tree first. Here the text is
// collected while the tags are read, with a stack of the open tags that follows
// the HTML5 rules. Only the repairs that move nodes are missing (eg. text
// between the cells of a table).

import '../cast.dart';
import '../errors.dart';
import 'html_entities.dart';
import 'modifiers.dart';

const Set<String> _excludeTags = <String>{
  'head', 'style', 'script', 'iframe', 'embed', 'applet', 'object', //
  'svg', 'img', 'picture', 'dialog', 'template', 'button', 'form', //
  'textarea', 'input', 'select', 'option',
};

const Set<String> _inlineTags = <String>{
  'a', 'abbr', 'acronym', 'b', 'bdo', 'big', 'br', 'button', //
  'cite', 'code', 'em', 'i', 'label', 'q', 'small', 'span', //
  'strong', 'strike', 'sub', 'sup', 'time',
};

const Set<String> _voidTags = <String>{
  'area', 'base', 'basefont', 'bgsound', 'br', 'col', 'embed', 'frame', //
  'hr', 'img', 'input', 'keygen', 'link', 'meta', 'param', 'source', //
  'track', 'wbr',
};

/// The content of these tags has no tags.
const Set<String> _rawTags = <String>{
  'iframe', 'noembed', 'noframes', 'noscript', 'plaintext', 'script', //
  'style', 'xmp', 'title', 'textarea',
};

/// The tags that belong to the (excluded) head when there is no content yet.
const Set<String> _headTags = <String>{
  'base', 'basefont', 'bgsound', 'link', 'meta', 'title', 'noframes', //
  'noscript', 'style', 'script', 'template',
};

/// The block tags that close an open `<p>`.
const Set<String> _closeP = <String>{
  'address', 'article', 'aside', 'blockquote', 'center', 'details', //
  'dialog', 'dir', 'div', 'dl', 'fieldset', 'figcaption', 'figure', //
  'footer', 'header', 'hgroup', 'main', 'menu', 'nav', 'ol', 'p', //
  'search', 'section', 'summary', 'ul', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', //
  'pre', 'listing', 'form', 'li', 'dd', 'dt', 'plaintext', 'hr', 'xmp',
};

/// The tags that an end tag of another name does not close.
const Set<String> _special = <String>{
  ..._closeP, ..._tableTags, 'applet', 'button', 'iframe', 'marquee', //
  'noembed', 'noframes', 'noscript', 'object', 'script', 'select', 'style', //
  'table', 'template', 'textarea', 'title',
};

/// The tags that are ignored outside of a table.
const Set<String> _tableTags = <String>{
  'caption', 'col', 'colgroup', 'frame', 'tbody', 'td', 'tfoot', 'th', //
  'thead', 'tr',
};

/// The search for an open tag stops at these tags.
const Set<String> _scope = <String>{
  'applet', 'caption', 'table', 'td', 'th', 'marquee', 'object', 'template',
};

/// The tags that end an open `<svg>` or `<math>`.
const Set<String> _breakout = <String>{
  'b', 'big', 'blockquote', 'body', 'br', 'center', 'code', 'dd', 'div', //
  'dl', 'dt', 'em', 'embed', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'head', //
  'hr', 'i', 'img', 'li', 'listing', 'menu', 'meta', 'nobr', 'ol', 'p', //
  'pre', 'ruby', 's', 'small', 'span', 'strong', 'strike', 'sub', 'sup', //
  'table', 'tt', 'u', 'ul', 'var',
};

const Set<String> _formatting = <String>{
  'a', 'b', 'big', 'code', 'em', 'font', 'i', 'nobr', 's', 'small', //
  'strike', 'strong', 'tt', 'u',
};

const Set<String> _headings = <String>{'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

final class ExcerptModifier implements Modifier {
  const ExcerptModifier(this.max, {this.withEllipsis = false});

  /// Validates the raw string arguments: `max, withEllipsis?`.
  factory ExcerptModifier.parse(List<String> args) {
    if (args.isEmpty) {
      throw const MessageException(
        'max argument is required - expected (max, withEllipsis?)',
      );
    }
    if (args.length > 2) {
      throw const MessageException(
        'too many arguments - expected (max, withEllipsis?)',
      );
    }
    final int max = toInt(args[0]);
    if (max <= 0) throw const MessageException('max argument must be > 0');
    return ExcerptModifier(
      max,
      withEllipsis: args.length > 1 && toBool(args[1]),
    );
  }

  /// approximate max excerpt length
  final int max;

  /// if enabled will add ellipsis when the plain text length > max
  final bool withEllipsis;

  /// Returns a plain text excerpt/short-description from a formatted html string
  /// (non-string values are kept untouched).
  @override
  Object? modify(Object? value) {
    // we don't throw an error because the modifier could be applied for a
    // missing expand field
    if (value is! String) return value;
    final String text = _TextExtractor(value, max).extract().trim();
    if (text.length <= max) return text;
    // count the characters and not the UTF-16 units
    final List<int> runes = text.runes.toList();
    if (runes.length <= max) return text;
    final String cut = String.fromCharCodes(runes, 0, max).trim();
    return withEllipsis ? '$cut...' : cut;
  }
}

class _Tag {
  const _Tag(this.name, {required this.isBlock, required this.skipped});

  final String name;
  final bool isBlock;

  /// Whether the content is not collected.
  final bool skipped;
}

class _TextExtractor {
  _TextExtractor(this.html, this.max);

  static final RegExp _notSpace = RegExp('[^\t\n\f\r ]');
  static final RegExp _spaces = RegExp('[\t\n\f\r ]+');

  final String html;
  final int max;

  final StringBuffer _out = StringBuffer();

  /// The UTF-8 bytes in [_out], which Go compares with [max].
  int _bytes = 0;
  bool _hasPrevSpace = false;
  bool _inBody = false;
  bool _hasForm = false;
  final List<_Tag> _open = <_Tag>[];

  bool get _skipped => _open.isNotEmpty && _open.last.skipped;

  /// There is enough text. New tags are not entered any more.
  /// (+2 for the extra whitespace suffix/prefix that will be trimmed later)
  bool get _isFull => _bytes > max + 2;

  void _space() {
    if (_hasPrevSpace) return;
    _out.write(' ');
    _bytes++;
    _hasPrevSpace = true;
  }

  void _text(String raw) {
    if (raw.isEmpty) return;
    if (!_inBody) {
      if (!raw.contains(_notSpace)) return;
      _inBody = true;
    }
    if (_skipped) return;
    String txt = raw.replaceAll(_spaces, ' ');
    if (_hasPrevSpace && txt.startsWith(' ')) txt = txt.substring(1);
    if (txt.isEmpty) return;
    _hasPrevSpace = txt.endsWith(' ');
    _out.write(txt);
    _bytes += byteLength(txt);
  }

  /// The position of an open tag, or -1.
  int _find(String name, [String? stop]) {
    for (int i = _open.length - 1; i >= 0; i--) {
      final String open = _open[i].name;
      if (open == name) return i;
      if (_scope.contains(open) || open == stop) return -1;
    }
    return -1;
  }

  void _closeFrom(int i) {
    if (i < 0) return;
    while (_open.length > i) {
      if (_open.removeLast().isBlock) _space();
    }
  }

  /// Closes the open `<li>` (or `<dd>`, `<dt>`) before a new one.
  void _closeItem(bool Function(String name) isItem) {
    for (int i = _open.length - 1; i >= 0; i--) {
      final String open = _open[i].name;
      if (isItem(open)) return _closeFrom(i);
      if (open == 'address' || open == 'div' || open == 'p') continue;
      if (_special.contains(open)) return;
    }
  }

  /// The position of the `<svg>` or `<math>` that is open now, or -1.
  int get _foreign {
    for (int i = _open.length - 1; i >= 0; i--) {
      switch (_open[i].name) {
        case 'svg' || 'math':
          return i;
        case 'foreignobject' || 'desc' || 'title':
          return -1;
      }
    }
    return -1;
  }

  /// Whether the content of the tag has to be read as plain text.
  bool _start(String name, bool selfClosing) {
    if (name == 'html' || name == 'body' || name == 'head') {
      if (name == 'body') _inBody = true;
      return false;
    }
    final bool inHead = !_inBody && _headTags.contains(name);
    if (!inHead) _inBody = true;

    final int foreign = _foreign;
    if (foreign >= 0 && !_breakout.contains(name)) {
      if (!selfClosing) _push(name);
      return false;
    }
    _closeFrom(foreign);

    final int select = _find('select');
    if (select >= 0) {
      switch (name) {
        case 'select':
          _closeFrom(select);
          return false;
        case 'input' || 'keygen' || 'textarea':
          _closeFrom(select);
        case 'script' || 'template':
          break;
        default:
          return false; // ignored
      }
    }
    if (name == 'form' && _hasForm) return false;
    if (_tableTags.contains(name) && _find('table') < 0 && !_inTable) {
      return false;
    }
    if (name == 'button') _closeFrom(_find('button'));
    if (name == 'li') _closeItem((String open) => open == 'li');
    if (name == 'dd' || name == 'dt') {
      _closeItem((String open) => open == 'dd' || open == 'dt');
    }
    if (_closeP.contains(name)) _closeFrom(_find('p', 'button'));
    if (_open.isNotEmpty &&
        _headings.contains(name) &&
        _headings.contains(_open.last.name)) {
      _closeFrom(_open.length - 1);
    }
    if (name == 'form') _hasForm = true;

    if (_voidTags.contains(name) ||
        selfClosing && (name == 'svg' || name == 'math')) {
      if (!_skipped && !_excludeTags.contains(name) && name != 'br') _space();
      return false;
    }
    _push(name, excluded: inHead);
    return _rawTags.contains(name);
  }

  void _push(String name, {bool excluded = false}) {
    final bool skipped =
        _skipped || excluded || _excludeTags.contains(name);
    final bool isBlock = !skipped && !_inlineTags.contains(name);
    if (isBlock) _space();
    _open.add(_Tag(name, isBlock: isBlock, skipped: skipped || _isFull));
  }

  /// Whether the innermost scope is a part of a table.
  bool get _inTable =>
      _open.any((_Tag t) => t.name == 'table') &&
      _open.lastWhere((_Tag t) => _scope.contains(t.name)).name != 'object';

  void _end(String name) {
    final int foreign = _foreign;
    if (foreign >= 0) {
      for (int i = _open.length - 1; i >= foreign; i--) {
        if (_open[i].name == name) return _closeFrom(i);
      }
    }
    if (name == 'br') {
      _inBody = true;
      return; // the same as <br>
    }
    if (name != 'select' && _find('select') >= 0 && !_rawTags.contains(name)) {
      return; // ignored
    }
    if (name == 'form') {
      _hasForm = false;
      final int i = _find(name);
      if (i < 0) return;
      // the other open tags stay open
      if (_open.removeAt(i).isBlock) _space();
      return;
    }
    if (name == 'p') {
      final int i = _find(name, 'button');
      if (i >= 0) return _closeFrom(i);
      // makes a new empty element
      _inBody = true;
      if (!_skipped) _space();
      return;
    }
    if (_headings.contains(name)) {
      for (int i = _open.length - 1; i >= 0; i--) {
        if (_headings.contains(_open[i].name)) return _closeFrom(i);
        if (_scope.contains(_open[i].name)) return;
      }
      return;
    }
    if (_special.contains(name)) return _closeFrom(_find(name));

    for (int i = _open.length - 1; i >= 0; i--) {
      if (_open[i].name == name) return _closeFrom(i);
      if (!_special.contains(_open[i].name)) continue;
      // a block inside of a formatting tag stays open
      if (_formatting.contains(name)) {
        final int at = _find(name);
        if (at >= 0) _open.removeAt(at);
      }
      return;
    }
  }

  static bool _isLetter(int c) => (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;

  static bool _isSpace(int c) =>
      c == 0x20 || c >= 0x09 && c <= 0x0D && c != 0x0B;

  String extract() {
    // the html and body elements
    _space();
    final int n = html.length;
    int i = 0;
    int textStart = 0;
    void flush(int end) {
      if (end > textStart) {
        _text(decodeHtmlEntities(html.substring(textStart, end)));
      }
    }

    while (i < n) {
      final int lt = html.indexOf('<', i);
      if (lt < 0 || lt + 1 >= n) break;
      final int c = html.codeUnitAt(lt + 1);
      if (c == 0x21 || c == 0x3F) {
        // comments and the doctype
        flush(lt);
        int end;
        if (html.startsWith('<!--', lt)) {
          if (html.startsWith('<!-->', lt)) {
            end = lt + 5;
          } else if (html.startsWith('<!--->', lt)) {
            end = lt + 6;
          } else {
            final int a = html.indexOf('-->', lt + 4);
            final int b = html.indexOf('--!>', lt + 4);
            end = a < 0 && b < 0
                ? n
                : b < 0 || a >= 0 && a < b
                ? a + 3
                : b + 4;
          }
        } else {
          final int a = html.indexOf('>', lt);
          end = a < 0 ? n : a + 1;
        }
        i = textStart = end;
        continue;
      }
      if (c == 0x2F && lt + 2 < n) {
        final int d = html.codeUnitAt(lt + 2);
        if (_isLetter(d)) {
          flush(lt);
          final (String name, int end, _) = _readTag(lt + 2);
          i = textStart = end;
          if (end <= n) _end(name);
          continue;
        }
        // a bogus comment
        flush(lt);
        final int a = html.indexOf('>', lt);
        i = textStart = a < 0 ? n : a + 1;
        continue;
      }
      if (!_isLetter(c)) {
        i = lt + 1; // a plain "<"
        continue;
      }
      flush(lt);
      final (String name, int end, bool selfClosing) = _readTag(lt + 1);
      i = textStart = end;
      if (end > n) break; // an unfinished tag is dropped
      if (_start(name, selfClosing)) i = textStart = _readRaw(name, end);
    }
    flush(n);
    return _out.toString();
  }

  /// Reads a tag from its name on. The end is after the last character when the
  /// tag is not closed.
  (String, int, bool) _readTag(int start) {
    final int n = html.length;
    int i = start;
    while (i < n) {
      final int c = html.codeUnitAt(i);
      if (_isSpace(c) || c == 0x2F || c == 0x3E) break;
      i++;
    }
    final String name = html.substring(start, i).toLowerCase();
    while (i < n) {
      final int c = html.codeUnitAt(i);
      if (c == 0x3E) {
        return (name, i + 1, html.codeUnitAt(i - 1) == 0x2F);
      }
      if (c == 0x3D) {
        // a value, that can have quotes
        i++;
        while (i < n && _isSpace(html.codeUnitAt(i))) {
          i++;
        }
        if (i < n && (html[i] == '"' || html[i] == "'")) {
          final int close = html.indexOf(html[i], i + 1);
          if (close < 0) break;
          i = close + 1;
        } else {
          while (i < n &&
              !_isSpace(html.codeUnitAt(i)) &&
              html.codeUnitAt(i) != 0x3E) {
            i++;
          }
          if (i < n && html[i] == '>') return (name, i + 1, false);
        }
        continue;
      }
      i++;
    }
    return (name, n + 1, false);
  }

  /// Reads the content of a tag that has no tags, and closes it.
  int _readRaw(String name, int start) {
    final int n = html.length;
    int end = n;
    int next = n;
    if (name != 'plaintext') {
      int i = start;
      while (true) {
        i = html.indexOf('</', i);
        if (i < 0) break;
        final int after = i + 2 + name.length;
        if (after < n &&
            html.substring(i + 2, after).toLowerCase() == name &&
            (_isSpace(html.codeUnitAt(after)) ||
                html[after] == '/' ||
                html[after] == '>')) {
          end = i;
          next = _readTag(i + 2).$2;
          break;
        }
        i += 2;
      }
    }
    final String content = html.substring(start, end);
    _text(name == 'title' ? decodeHtmlEntities(content) : content);
    _end(name);
    return next > n ? n : next;
  }
}
