// No upstream file: turns the actions of Go templates into the syntax of dox_view, which parses and runs them.
// What dox_view writes itself (`{{ name }}`, `@if(...)`) stays as it is.
import 'dart:convert';
import 'dart:math' show min;

import 'package:dox_view/dox_view.dart' show SafeString;

import '../cast.dart' show formatValue;
import '../html_entities.dart' show unescapeHtml;

class TemplateException implements Exception {
  const TemplateException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// What the translated templates call, as `_c`. They write a value for the place where it is.
final Map<String, Function> templateHelpers = <String, Function>{
  'len': (Object? v) => switch (v) {
    final String s => utf8.encode(s).length,
    final Map<Object?, Object?> m => m.length,
    final Iterable<Object?> l => l.length,
    _ => throw TemplateException('len of type ${v.runtimeType}'),
  },
  'raw': (Object? v) => v is String ? SafeString(v) : throw const TemplateException('raw: expected a string'),
  'text': (Object? v) => v is SafeString ? v : _text(v),
  'attr': _text,
  'url': (Object? v) => RegExp(r'^(?:(?:https?|mailto):|[^:]*(?:/|$))', caseSensitive: false).hasMatch(_text(v)) ? _text(v) : '#$_unsafe',
  'query': (Object? v) => Uri.encodeComponent(_text(v)),
  'css': (Object? v) => RegExp(r'^(?!.*(?:--|expression))[\w#%., +-]*$', caseSensitive: false).hasMatch(_text(v)) ? _text(v) : _unsafe,
  // for an attribute these are escaped once more
  'js': _json,
  'jsString': _jsString,
  'script': (Object? v) => SafeString(_json(v)),
  'scriptString': (Object? v) => SafeString(_jsString(v)),
};

const String _unsafe = 'ZgotmplZ';

String _text(Object? v) => v == null ? '' : formatValue(v);

// (a slash could end a regexp or a comment, the others are for a template literal)
String _json(Object? v) => SafeString.json(v is SafeString ? v.value : v).value.replaceAll('/', r'\/').replaceAll('`', r'\u0060').replaceAll(r'$', r'\u0024');

String _jsString(Object? v) {
  final String s = _json(_text(v));
  return s.substring(1, s.length - 1).replaceAll(r'\"', r'\u0022');
}

/// A part of the template that ends with `{{end}}`.
class _Block {
  _Block(this.kind, this.dot, this.name, this.outerDot, List<String> html) : start = html, html = html;

  final String kind;

  /// The variable that has the `.` of Go.
  String dot;
  final String name, outerDot;

  /// The text of the template [name] up to here. There is more than one when the branches before end in another place.
  List<String> html;

  /// [html] at the start, which is also where the `{{else}}` part starts.
  final List<String> start;

  /// [html] at the end of the parts before this one.
  final List<String> ends = <String>[];
  bool hasElse = false;

  void add(String s) => html = <String>[for (final String h in html) '$h$s'];
}

/// One text of each [_signature].
List<String> _merge(Iterable<String> html) => <String, String>{for (final String h in html) _signature(h): h}.values.toList();

final RegExp _action = RegExp(
  r'''\{\{\{[\s\S]*?\}\}\}|\{\{--[\s\S]*?--\}\}|\{\{(-\s)?(/\*[\s\S]*?\*/|(?:"(?:\\.|[^"\\])*"|`[^`]*`|'(?:\\.|[^'\\])*'|[^"'`}]|\}(?!\}))*?)(\s-)?\}\}''',
);

/// Adds the templates of [source] to [templates]: the one with [name], and the ones that it defines.
void translateTemplate(String name, String source, Map<String, String> templates, Set<String> functions) {
  final Map<String, StringBuffer> out = <String, StringBuffer>{name: StringBuffer()};
  final List<_Block> blocks = <_Block>[_Block('', '_', name, '_', const <String>[''])];
  int count = 0, last = 0;
  bool trim = false;

  Never fail(String message, [int? at]) =>
      throw TemplateException('template: $name:${'\n'.allMatches(source.substring(0, at ?? source.length)).length + 1}: $message');

  void text(String s) {
    out[blocks.last.name]!.write(s);
    blocks.last.add(s);
  }

  // what is in [name] is written for text, and what follows it too
  void checkText(String what, [int? at]) {
    if (blocks.last.html.any((String h) => _place(h).kind != 'text')) fail('$what must be in the text of the HTML', at);
  }

  // (dox_view takes a tag only after a separator, and removes the line of a tag that is alone on it)
  void tag(String s) => out[blocks.last.name]!.write("{{''}}$s{{''}}");

  // the next round starts where this one ends
  void checkRange(_Block block, int at) {
    // (whether a slash starts a regexp may differ: the parts of a list start after `[` and end after `,`)
    String place(String html) => _signature(html).replaceFirst(_slash, '');
    final Set<String> start = block.start.map(place).toSet();
    if (!start.containsAll(block.html.map(place))) fail('{{range}} must end in the same place as it starts', at);
  }

  for (final Match m in _action.allMatches(source)) {
    String before = source.substring(last, m.start);
    if (trim) before = before.trimLeft();
    final String? code = m[2]?.trim();
    final _Block block = blocks.last;

    (String, List<String>)? words;
    _Expression? e;
    try {
      if (code != null && !code.startsWith('/*')) {
        words = _keyword(code);
        e = _Expression.read(words.$2.last, block.dot, functions);
      }
    } on TemplateException catch (error) {
      fail(error.message, m.start);
    }
    if (code == null || words != null && words.$1 == '' && e == null) {
      // something of dox_view
      text(before);
      out[block.name]!.write(m[0]);
      block.add(_value);
      trim = false;
      last = m.end;
      continue;
    }
    if (m[1] != null) before = before.trimRight();
    text(before);
    trim = m[3] != null;
    last = m.end;
    if (words == null) continue; // a comment

    String value() => e?.value ?? fail('missing value for ${words!.$1}', m.start);
    switch (words.$1) {
      case '':
        if (e!.names.isNotEmpty) {
          tag('@${e.assign ? 'assign' : 'let'}(${e.names.last} = ${e.value})');
          continue;
        }
        final String helper;
        try {
          final String after = source.substring(m.end);
          final Set<String> helpers = <String>{for (final String h in block.html) _helperFor(h, after)};
          if (helpers.length > 1) throw const TemplateException('the parts of an {{if}} or {{range}} before this value end in different places');
          helper = helpers.single;
        } on TemplateException catch (error) {
          fail(error.message, m.start);
        }
        out[block.name]!.write('{{ _c.$helper(${e.value}) }}');
        block.add(_value);
      case 'if':
        final String v = value();
        if (e!.names.isNotEmpty) tag('@let(${e.names.last} = $v)');
        tag('@if(${e.names.isEmpty ? v : e.names.last})');
        blocks.add(_Block('if', block.dot, block.name, block.dot, block.html));
      case 'with':
        final String v = value(), dot = e!.names.isEmpty ? '_${++count}' : e.names.last;
        tag('@let($dot = $v)');
        tag('@if($dot)');
        blocks.add(_Block('with', dot, block.name, block.dot, block.html));
      case 'range':
        final String v = value(), dot = e!.names.isEmpty ? '_${++count}' : e.names.last;
        tag('@each(${e.names.length == 2 ? '($dot, ${e.names.first})' : dot} in $v)');
        blocks.add(_Block('range', dot, block.name, block.dot, block.html));
      case 'else' || 'else if':
        if (!const <String>{'if', 'with', 'range'}.contains(block.kind) || words.$1 == 'else if' && block.kind != 'if') {
          fail('unexpected {{$code}}', m.start);
        }
        tag(words.$1 == 'else' ? '@else' : '@elseif(${value()})');
        if (block.kind == 'range') checkRange(block, m.start);
        block
          ..ends.addAll(block.html)
          ..hasElse = words.$1 == 'else'
          ..html = block.start
          ..dot = block.outerDot;
      case 'define' || 'block':
        final String body = words.$2.first;
        if (words.$1 == 'define' && blocks.length > 1) fail('unexpected {{define}}', m.start);
        if (words.$1 == 'block') checkText('{{block}}', m.start);
        if (words.$1 == 'block') tag('@include(${_quote(body)}, { _: ${value()} })');
        out[body] = StringBuffer();
        blocks.add(_Block('define', '_', body, '_', const <String>['']));
      case 'template':
        checkText('{{template}}', m.start);
        tag('@include(${_quote(words.$2.first)}, { _: ${words.$2.last == '' ? 'null' : value()} })');
      case 'end':
        if (blocks.length == 1) fail('unexpected {{end}}', m.start);
        if (block.kind == 'define') checkText('the end of "${block.name}"', m.start);
        blocks.removeLast();
        if (block.kind == 'define') continue;
        if (block.kind == 'range' && !block.hasElse) checkRange(block, m.start);
        blocks.last.html = _merge(<String>[...block.ends, ...block.html, if (!block.hasElse) ...block.start]);
        tag('@end');
    }
  }
  if (blocks.length > 1) fail('unexpected EOF');
  final String rest = source.substring(last);
  text(trim ? rest.trimLeft() : rest);
  checkText('the end of the template');

  out.forEach((String name, StringBuffer body) {
    // an empty one never replaces one that has content
    if ('$body'.trim() != '' || !templates.containsKey(name)) templates[name] = '$body';
  });
}

final RegExp _named = RegExp(r'^(define|block|template)\s+(?:"([^"\\]*)"|`([^`]*)`)\s*');
final RegExp _word = RegExp(r'^(if|range|with|end|else|define|block|template|break|continue)(?=[\s(.$"`]|$)\s*');

/// The keyword of an action, the name of a template and the expression after them.
(String, List<String>) _keyword(String code) {
  final Match? named = _named.firstMatch(code);
  if (named != null) return (named[1]!, <String>[named[2] ?? named[3]!, code.substring(named.end)]);
  final String? word = _word.firstMatch(code)?[1];
  if (word == null) return ('', <String>[code]);
  final String rest = code.substring(_word.firstMatch(code)!.end);
  if (word == 'else' && rest.startsWith(RegExp(r'if[\s(]'))) return ('else if', <String>[rest.substring(2).trim()]);
  if (const <String>{'define', 'block', 'template', 'break', 'continue'}.contains(word) || word == 'else' && rest != '') {
    throw TemplateException('{{$code}} is not supported');
  }
  return (word, <String>[rest]);
}

String _quote(String s) => "'${s.replaceAllMapped(RegExp(r"[\\']"), (Match m) => '\\${m[0]}').replaceAll('\n', r'\n')}'";

/// An expression of Go in the syntax of dox_view.
class _Expression {
  _Expression._(this._tokens, this._dot, this._functions);

  /// Null when it is empty or an expression of dox_view.
  static _Expression? read(String code, String dot, Set<String> functions) {
    final Match? set = _assign.firstMatch(code);
    final String rest = set == null ? code : code.substring(set.end);
    final List<String> tokens = <String>[];
    for (int at = 0; at < rest.length;) {
      final Match? m = _token.matchAsPrefix(rest, at);
      if (m == null) return null;
      if (m[0]!.trim() != '') tokens.add(m[0]!);
      at = m.end;
    }
    // (a name alone is a variable of dox_view, or a function)
    if (tokens.isEmpty || tokens.length == 1 && _name.hasMatch(tokens.first) && !functions.contains(tokens.first)) return null;
    final _Expression e = _Expression._(tokens, dot, functions);
    if (set != null) {
      e
        ..assign = set[3] == '='
        ..names = <String>[set[1]!, ?set[2]];
    }
    e.value = e._pipeline();
    if (e._at < tokens.length) throw TemplateException('unexpected "${tokens[e._at]}"');
    return e;
  }

  static final RegExp _assign = RegExp(r'^(\$\w+)\s*(?:,\s*(\$\w+)\s*)?(:?=)(?!=)\s*');
  static final RegExp _name = RegExp(r'^[A-Za-z_]\w*$');
  static final RegExp _token = RegExp(
    r'''\s+|"(?:\\.|[^"\\])*"|`[^`]*`|[+-]?(?:0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)(?![\w.])|\$\w*(?:\.\w+)*(?![\w.(\[?])|(?:\.[A-Za-z_]\w*)+(?![\w(\[?])|\.(?![\w.])|[A-Za-z_]\w*(?![\w.(\[?])|[()]|\|(?!\|)''',
  );

  final List<String> _tokens;
  final String _dot;
  final Set<String> _functions;
  int _at = 0;

  late final String value;
  List<String> names = const <String>[];
  bool assign = false;

  bool get _ends => _at >= _tokens.length || _tokens[_at] == ')' || _tokens[_at] == '|';

  String _pipeline() {
    String value = _command(null);
    while (_at < _tokens.length && _tokens[_at] == '|') {
      _at++;
      value = _command(value);
    }
    return value;
  }

  String _command(String? last) {
    if (_ends) throw const TemplateException('missing value');
    final String first = _tokens[_at];
    final bool function = _name.hasMatch(first) && !_constants.containsKey(first);
    final String target = function ? _tokens[_at++] : _operand();
    final List<String> args = <String>[];
    while (!_ends) {
      args.add(_operand());
    }
    if (last != null) args.add(last);
    if (function) return _call(target, args);
    if (args.isEmpty) return target;
    if (!first.contains(RegExp(r'^[.$].*\w$'))) throw TemplateException("can't give argument to non-function $first");
    return '$target(${args.join(', ')})';
  }

  static const Map<String, String> _constants = <String, String>{'true': 'true', 'false': 'false', 'nil': 'null'};

  String _operand() {
    final String t = _tokens[_at++];
    if (t == '(') {
      final String value = _pipeline();
      if (_at >= _tokens.length) throw const TemplateException('unclosed left paren');
      _at++;
      return '($value)';
    }
    if (t.startsWith('"')) {
      try {
        return _quote(jsonDecode(t) as String);
      } on FormatException {
        throw TemplateException('invalid syntax: $t');
      }
    }
    if (t.startsWith('`')) return _quote(t.substring(1, t.length - 1));
    if (t.startsWith('.')) return t == '.' ? _dot : '$_dot${t.replaceAll('.', '?.')}';
    if (t.startsWith(r'$')) return t.replaceFirst(RegExp(r'^\$(?!\w)'), '_').replaceAll('.', '?.');
    final num? number = num.tryParse(t);
    if (number != null) return '$number';
    if (_name.hasMatch(t)) return _constants[t] ?? _call(t, const <String>[]);
    throw TemplateException('unexpected "$t"');
  }

  static const Map<String, String> _operators = <String, String>{
    ...<String, String>{'eq': '==', 'ne': '!=', 'lt': '<', 'le': '<=', 'gt': '>', 'ge': '>=', 'and': '&&', 'or': '||'},
  };

  String _call(String name, List<String> args) {
    if (_functions.contains(name)) return '_f.$name(${args.join(', ')})';
    final String? operator = _operators[name];
    final bool logic = name == 'and' || name == 'or';
    if (switch (name) {
      'eq' => args.length < 2,
      'not' || 'len' || 'raw' => args.length != 1,
      'index' => args.isEmpty,
      _ => operator != null && (logic ? args.isEmpty : args.length != 2),
    }) {
      throw TemplateException('wrong number of args for $name: got ${args.length}');
    }
    return switch (name) {
      'eq' => '(${args.skip(1).map((String a) => '${args.first} == $a').join(' || ')})',
      'not' => '!(${args.first})',
      'len' || 'raw' => '_c.$name(${args.first})',
      'index' => '${args.first}${args.skip(1).map((String a) => '[$a]').join()}',
      _ when operator != null => '(${args.join(' $operator ')})',
      _ => throw TemplateException('function "$name" not defined'),
    };
  }
}

// ---- where a value is ----

final RegExp _tagStart = RegExp('</?([a-zA-Z][^\\s/>]*)');
final RegExp _attrName = RegExp('([^\\s"\'=<>/]+)\\s*=\\s*\$');
final RegExp _urlAttr = RegExp(r'^(?:action|background|cite|data|formaction|href|icon|longdesc|manifest|poster|profile|xmlns.*|.*:href|.*(?:src|uri|url).*)$');

/// Stands for a value in the text before another value. It can be empty.
const String _value = '\u0001';

/// Where the text [html] ends: in `text`, a `comment`, a `tag`, an attribute, a `script` or a `style`. With the
/// content of the attribute or script up to there, the quote and the name of the attribute.
({String kind, String content, String quote, String name}) _place(String html) {
  html = html.replaceAll('\u0130', 'i'); // the only character that gets longer in lower case
  final String lower = html.toLowerCase();
  for (int i = lower.indexOf('<'); i >= 0; i = lower.indexOf('<', i)) {
    if (lower.startsWith('<!--', i)) {
      final int end = lower.indexOf('-->', i + 4);
      if (end < 0) return (kind: 'comment', content: '', quote: '', name: '');
      i = end;
      continue;
    }
    final Match? name = _tagStart.matchAsPrefix(lower, i);
    if (name == null) {
      // a value can be the name of the tag
      if (lower.substring(i).contains(RegExp('^</?(?:$_value|\$)'))) return (kind: 'tag', content: '', quote: '', name: '');
      i++;
      continue;
    }
    String? quote;
    int open = -1, end = name.end;
    for (; end < lower.length && (quote != null || lower[end] != '>'); end++) {
      final String c = lower[end];
      if (quote == null && (c == '"' || c == "'")) {
        quote = c;
        open = end;
      } else if (c == quote) {
        quote = null;
      }
    }
    if (end == lower.length) {
      if (quote == null) return (kind: 'tag', content: '', quote: '', name: '');
      final String attr = _attrName.firstMatch(lower.substring(i, open))?[1] ?? '';
      return (kind: 'attr', content: html.substring(open + 1), quote: quote, name: attr);
    }
    final String tag = name[1]!;
    if ((tag == 'script' || tag == 'style') && lower[i + 1] != '/') {
      final int close = lower.indexOf('</$tag', end);
      if (close < 0) {
        final bool isText = tag == 'script' && _isTextScript(lower.substring(name.end, end));
        return (kind: isText ? 'text' : tag, content: html.substring(end + 1), quote: '', name: isText ? 'script' : '');
      }
      i = close;
      continue;
    }
    i = end;
  }
  return (kind: 'text', content: '', quote: '', name: '');
}

final RegExp _attribute = RegExp(r'''([^\s"'=<>/]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))''');
final RegExp _textType = RegExp(r'^text/(?!(?:x-)?(?:java|ecma|live|j)script)[\w.+-]+$');

/// Whether a script with these [attributes] is only text for the browser, like `type="text/template"`.
bool _isTextScript(String attributes) {
  for (final Match m in _attribute.allMatches(attributes)) {
    if (m[1] == 'type') return _textType.hasMatch(unescapeHtml(m[2] ?? m[3] ?? m[4]!).split(';').first.trim());
  }
  return false;
}

/// The helper that makes a value safe between the text [html] and [after]. dox_view only knows the one for text.
///
/// It throws for a place where no helper can do that.
String _helperFor(String html, String after) {
  final (:String kind, :String content, quote: _, :String name) = _place(html);
  return switch (kind) {
    'tag' => throw const TemplateException('a value in a tag must be in a quoted attribute, like title="{{.title}}"'),
    'attr' => _attrHelper(name, content, after),
    'script' => _inString(content, after) ? 'scriptString' : 'script',
    'style' => 'css',
    _ => 'text',
  };
}

/// The same for two texts when the values after them need the same helpers.
String _signature(String html) {
  final (:String kind, :String content, :String quote, :String name) = _place(html);
  String helper(String after) {
    try {
      return _helperFor(html, after);
    } on TemplateException catch (e) {
      return e.message;
    }
  }

  final String script = switch (kind) {
    'script' => _scriptPlace(content),
    'attr' when _isEvent(name) => _scriptPlace(unescapeHtml(content)),
    _ => '',
  };
  return <String>[kind, quote, name, helper(''), helper('"'), helper("'"), script].join('\n');
}

String _withoutData(String name) => name.startsWith('data-') ? name.substring(5) : name;

bool _isEvent(String name) => _withoutData(name).startsWith('on');

String _attrHelper(String rawName, String rawValue, String after) {
  final String name = _withoutData(rawName);
  // the browser reads `&quot;` as a quote
  final String value = unescapeHtml(rawValue);
  if (name == '' || name == 'srcdoc') throw TemplateException('a value is not safe in the attribute "$rawName"');
  if (_isEvent(name)) return _inString(value, unescapeHtml(after.substring(0, min(after.length, 10)))) ? 'jsString' : 'js';
  if (name == 'style') return 'css';
  final String fixed = value.replaceAll(_value, '');
  if (name == 'content') return fixed.contains(RegExp(r'url\s*=\s*$', caseSensitive: false)) ? 'url' : 'attr';
  if (!_urlAttr.hasMatch(name)) return 'attr';
  // a tag of dox_view can write nothing
  if (fixed.contains(RegExp('@!?[A-Za-z]+\\s*(?:\\(|\$)|@(?:end|else)'))) {
    throw TemplateException('a value can not follow a tag of Dox in the URL of "$rawName"');
  }
  if (fixed.trim().replaceAll(RegExp(r'[\x00-\x20]'), '') == '') return 'url';
  return fixed.contains(RegExp('[?#]')) ? 'query' : 'attr';
}

final RegExp _jsSpace = RegExp(
  r'\s+|(?://|<!--|(?<=(?:^|[\n\r\u2028\u2029])\s*)-->)[^\n\r\u2028\u2029]*|/\*[\s\S]*?(?:\*/|$)',
);
final RegExp _jsQuoted = RegExp(r'''(?:"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*')''');
final RegExp _jsTemplate = RegExp(r'(?:\\[\s\S]|\$(?!\{)|[^`\\$])*');
final RegExp _jsRegexp = RegExp(r'/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\[\n])+/');
final RegExp _jsWord = RegExp(r'[\w$]+|\+\+|--');
final RegExp _beforeRegexp = RegExp(
  r'^(?:|[-+.,<>=*%&|^?!~(\[:;{}/]|break|case|continue|delete|do|else|finally|in|instanceof|return|throw|try|typeof|void)$',
);

/// What [_scriptPlace] adds where a slash starts a regular expression.
const String _slash = ' /';

/// Where the script [js] ends: in `code`, a `comment` (with its start), `"` or `'` (just after the quote), or in a `part`
/// of a string, a template literal or a `regexp`. The numbers are the open braces in each `${`.
String _scriptPlace(String js) {
  final List<int> braces = <int>[];
  String last = ''; // the last token of the code
  int at = 0;

  // goes to the end of a template literal or to its next `${`. False when [js] ends before.
  bool template() {
    at = _jsTemplate.matchAsPrefix(js, at)!.end;
    if (at == js.length || js[at] == r'\') return false;
    last = js[at] == '`' ? '`' : '{';
    if (last == '{') braces.add(0);
    at += last == '{' ? 2 : 1;
    return true;
  }

  while (at < js.length) {
    final Match? space = _jsSpace.matchAsPrefix(js, at);
    if (space != null) {
      at = space.end;
      final String s = space[0]!;
      final bool block = s.startsWith('/*');
      if (at == js.length && s.trim() != '' && !(block && s.length > 3 && s.endsWith('*/'))) {
        return 'comment ${block ? '/*' : '//'} $braces${_beforeRegexp.hasMatch(last) ? _slash : ''}';
      }
      continue;
    }
    final String c = js[at];
    Match? token;
    if (c == '"' || c == "'") {
      token = _jsQuoted.matchAsPrefix(js, at);
      if (token == null) return at == js.length - 1 ? '$c $braces' : 'part $c $braces';
    } else if (c == '/' && _beforeRegexp.hasMatch(last)) {
      token = _jsRegexp.matchAsPrefix(js, at);
      if (token == null) return 'regexp';
    } else if (c == '`' || c == '}' && braces.isNotEmpty && braces.last == 0) {
      if (c == '}') braces.removeLast();
      at++;
      if (!template()) return 'part ` $braces';
      continue;
    } else {
      token = _jsWord.matchAsPrefix(js, at);
      if (braces.isNotEmpty && (c == '{' || c == '}')) braces.last += c == '{' ? 1 : -1;
    }
    // (a slash after a string or a regexp divides)
    last = c == '/' && token != null ? ')' : token?[0] ?? c;
    at = token?.end ?? at + 1;
  }
  return 'code $braces${_beforeRegexp.hasMatch(last) ? _slash : ''}';
}

/// Whether a value after the script [before] is the whole content of a string. It throws when it is a part of one.
bool _inString(String before, String after) {
  final String place = _scriptPlace(before);
  if (place.startsWith('co')) return false; // code or comment
  if (place == 'regexp') throw const TemplateException('a value can not be in a regular expression');
  if (!place.startsWith('part') && after.startsWith(place[0])) return true;
  throw const TemplateException('a value can not be a part of a string in a script, write "Hi " + {{.name}}');
}
