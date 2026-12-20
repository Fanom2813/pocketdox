// Ported from: tools/mailer/html2text.go
//
// Go builds the whole HTML 5 tree. This reads the tags in one pass, which gives the same
// text unless the tags are badly nested.
import '../html_entities.dart';

const Set<String> _tagsToSkip = <String>{
  'style', 'script', 'iframe', 'applet', 'object', 'svg', 'img', //
  'button', 'form', 'textarea', 'input', 'select', 'option', 'template',
};

const Set<String> _inlineTags = <String>{
  'a', 'span', 'small', 'strike', 'strong', //
  'sub', 'sup', 'em', 'b', 'u', 'i',
};

/// Their content has no tags.
const Set<String> _rawTags = <String>{'style', 'script', 'iframe', 'textarea', 'title'};

const Set<String> _voidTags = <String>{'img', 'input'};

final RegExp _whitespace = RegExp(r'[\t\n\f\r ]+');
final RegExp _attribute = RegExp(r'''([^\s=/"'>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?''');

/// Very rudimentary auto HTML to Text mail body converter.
///
/// Caveats:
/// - This method doesn't check for correctness of the HTML document.
/// - Links will be converted to "[text](url)" format.
/// - List items (<li>) are prefixed with "- ".
/// - Indentation is stripped (both tabs and spaces).
/// - Trailing spaces are preserved.
/// - Multiple consequence newlines are collapsed as one unless multiple <br> tags are used.
String html2Text(String html) {
  final StringBuffer out = StringBuffer();
  StringBuffer? link;
  String href = '';
  bool canAddNewLine = false;

  void addText(String raw) {
    String text = unescapeHtml(raw).replaceAll(_whitespace, ' ');
    // the prev node has new line so it is safe to trim the indentation
    if (!canAddNewLine && text.startsWith(' ')) text = text.substring(1);
    if (text == '') return;
    (link ?? out).write(text);
    canAddNewLine = true;
  }

  void newLine() {
    (link ?? out).write('\r\n');
    canAddNewLine = false;
  }

  // format links as [label](href)
  void closeLink() {
    if (link == null) return;
    final String label = '$link'.trim();
    out.write('[${label == '' ? 'LINK' : label}]');
    if (href != '') out.write('($href)');
    link = null;
  }

  int i = 0;
  String skipping = ''; // the outer tag that is left out
  int depth = 0;
  while (i < html.length) {
    int open = html.indexOf('<', i);
    while (open >= 0 && !_isTag(html, open)) {
      open = html.indexOf('<', open + 1);
    }
    if (open < 0) open = html.length;
    if (skipping == '' && open > i) addText(html.substring(i, open));
    if (open == html.length) break;

    if (html.startsWith('<!--', open)) {
      final int end = html.indexOf('-->', open + 2);
      i = end < 0 ? html.length : end + 3;
      continue;
    }
    final int close = _tagEnd(html, open);
    i = close + 1;
    if (html[open + 1] == '!' || html[open + 1] == '?') continue;

    final bool isEnd = html[open + 1] == '/';
    final int nameStart = open + (isEnd ? 2 : 1);
    int nameEnd = nameStart;
    while (nameEnd < close && !_endsName(html.codeUnitAt(nameEnd))) {
      nameEnd++;
    }
    final String tag = html.substring(nameStart, nameEnd).toLowerCase();

    if (skipping != '') {
      if (tag == skipping && (depth += isEnd ? -1 : 1) == 0) skipping = '';
      continue;
    }
    if (isEnd) {
      if (tag == 'a') closeLink();
      continue;
    }
    final String attributes = close > nameEnd ? html.substring(nameEnd, close) : '';

    if (_tagsToSkip.contains(tag)) {
      if (_voidTags.contains(tag) || tag == 'svg' && attributes.endsWith('/')) continue;
      if (_rawTags.contains(tag)) {
        i = _rawEnd(html, i, tag);
      } else {
        skipping = tag;
        depth = 1;
      }
      continue;
    }

    if (tag == 'a') {
      closeLink();
      link = StringBuffer();
      href = _href(attributes);
    } else if (tag == 'br') {
      // always write new lines when <br> tag is used
      newLine();
    } else if (canAddNewLine && !_inlineTags.contains(tag)) {
      newLine();
    }
    // prefix list items with dash
    if (tag == 'li') (link ?? out).write('- ');

    if (tag == 'title') {
      final int end = _rawEnd(html, i, tag);
      addText(html.substring(i, end));
      i = end;
      // the body comes after the head
      if (canAddNewLine) newLine();
    }
  }
  closeLink();
  return '$out'.trim();
}

bool _isTag(String s, int at) {
  if (at + 1 >= s.length) return false;
  int c = s.codeUnitAt(at + 1);
  if (c == 0x21 || c == 0x3F) return true;
  if (c == 0x2F && at + 2 < s.length) c = s.codeUnitAt(at + 2);
  c |= 0x20;
  return c >= 0x61 && c <= 0x7A;
}

bool _endsName(int c) => c <= 0x20 || c == 0x2F || c == 0x3E;

/// The position of the ">" of a tag. A ">" inside of quotes does not count.
int _tagEnd(String s, int from) {
  int quote = 0;
  for (int i = from; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (quote != 0) {
      if (c == quote) quote = 0;
    } else if (c == 0x3E) {
      return i;
    } else if ((c == 0x22 || c == 0x27) && s[from + 1] != '!') {
      quote = c;
    }
  }
  return s.length;
}

/// Where the end tag of a raw text element starts.
int _rawEnd(String s, int from, String tag) {
  final int at = s.indexOf(RegExp('</$tag', caseSensitive: false), from);
  return at < 0 ? s.length : at;
}

String _href(String attributes) {
  for (final RegExpMatch m in _attribute.allMatches(attributes)) {
    if (m[1]!.toLowerCase() == 'href') return unescapeHtml(m[2] ?? m[3] ?? m[4] ?? '');
  }
  return '';
}
