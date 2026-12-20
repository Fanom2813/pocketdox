// No upstream file: Go's text/template/parse, for the template package.
// Copyright 2011 The Go Authors. BSD licence.

/// An error of a template, with the text that Go gives.
class TemplateException implements Exception {
  const TemplateException(this.message);
  final String message;

  @override
  String toString() => message;
}

sealed class Node {
  Node(this.line);
  final int line;
  Node copy();
}

class TextNode extends Node {
  TextNode(super.line, this.text);
  String text;

  @override
  TextNode copy() => TextNode(line, text);
}

class ActionNode extends Node {
  ActionNode(super.line, this.pipe);
  final Pipe pipe;

  @override
  ActionNode copy() => ActionNode(line, pipe.copy());
}

enum BranchKind { ifKind, range, withKind }

class BranchNode extends Node {
  BranchNode(super.line, this.kind, this.pipe, this.list, this.elseList);
  final BranchKind kind;
  final Pipe pipe;
  final List<Node> list;
  final List<Node>? elseList;

  String get keyword => switch (kind) {
    BranchKind.ifKind => 'if',
    BranchKind.range => 'range',
    BranchKind.withKind => 'with',
  };

  @override
  BranchNode copy() => BranchNode(
    line,
    kind,
    pipe.copy(),
    copyNodes(list),
    elseList == null ? null : copyNodes(elseList!),
  );
}

class TemplateNode extends Node {
  TemplateNode(super.line, this.name, this.pipe);
  String name;
  final Pipe? pipe;

  @override
  TemplateNode copy() => TemplateNode(line, name, pipe?.copy());
}

/// `{{break}}` or `{{continue}}`.
class JumpNode extends Node {
  JumpNode(super.line, this.isBreak);
  final bool isBreak;

  @override
  JumpNode copy() => JumpNode(line, isBreak);
}

List<Node> copyNodes(List<Node> nodes) => <Node>[
  for (final Node n in nodes) n.copy(),
];

class Pipe {
  Pipe(this.decl, this.isAssign, this.cmds);

  /// The variables that get the value.
  final List<String> decl;

  /// `=` and not `:=`.
  final bool isAssign;

  /// The arguments of each command. The first one is the command itself.
  List<List<Expr>> cmds;

  // the expressions never change, only the list of commands
  Pipe copy() => Pipe(decl, isAssign, cmds.toList());
}

sealed class Expr {
  const Expr();
}

class DotExpr extends Expr {
  const DotExpr();

  @override
  String toString() => '.';
}

/// `nil`, a bool, a number or a text.
class ValueExpr extends Expr {
  const ValueExpr(this.value);
  final Object? value;

  @override
  String toString() => value == null ? 'nil' : '$value';
}

/// A function name.
class IdentExpr extends Expr {
  const IdentExpr(this.name);
  final String name;

  @override
  String toString() => name;
}

/// `$x`
class VariableExpr extends Expr {
  const VariableExpr(this.name);
  final String name;

  @override
  String toString() => name;
}

/// `.a.b`, `$x.a.b` or `(pipe).a.b`. A null [target] is the dot.
class FieldExpr extends Expr {
  const FieldExpr(this.target, this.names);
  final Expr? target;
  final List<String> names;

  @override
  String toString() => '${target ?? ''}.${names.join('.')}';
}

class PipeExpr extends Expr {
  const PipeExpr(this.pipe);
  final Pipe pipe;

  @override
  String toString() => '(pipeline)';
}

enum _T { end, space, field, variable, ident, number, string, char, pipe, left, right, assign, declare, comma, dot }

typedef _Token = (_T type, String text, int line);

/// Parses [source] and adds its templates to [set].
class TemplateParser {
  TemplateParser(this.name, this.source, this.set, this.isFunction);

  final String name;
  final String source;
  final Map<String, List<Node>> set;
  final bool Function(String name) isFunction;

  int _pos = 0;
  int _line = 1;

  /// The text of the next action, in tokens.
  List<_Token> _tokens = const <_Token>[];
  int _i = 0;

  List<String> _vars = <String>[r'$'];
  int _rangeDepth = 0;

  Never _fail(String message, [int? line]) =>
      throw TemplateException('template: $name:${line ?? _line}: $message');

  static final RegExp _blank = RegExp(r'^\s*$');
  static const String _spaces = ' \t\r\n';

  void parse() {
    final List<Node> root = <Node>[];
    while (true) {
      final String? keyword = _next(root, top: true);
      if (keyword == null) break;
      _fail('unexpected {{$keyword}}');
    }
    _add(name, root);
  }

  /// An empty body never replaces a template that has one.
  void _add(String name, List<Node> nodes) {
    final List<Node>? old = set[name];
    if (old == null || _hasContent(old) == false || _hasContent(nodes)) {
      set[name] = nodes;
    }
  }

  static bool _hasContent(List<Node> nodes) =>
      nodes.any((Node n) => n is! TextNode || !_blank.hasMatch(n.text));

  /// Parses until `{{end}}` or `{{else}}` and gives that keyword.
  (List<Node>, String) _list() {
    final List<Node> nodes = <Node>[];
    final String? keyword = _next(nodes);
    if (keyword == null) _fail('unexpected EOF');
    return (nodes, keyword);
  }

  bool _trim = false;

  String? _next(List<Node> out, {bool top = false}) {
    while (true) {
      // the text up to the next action
      final int open = source.indexOf('{{', _pos);
      String text = source.substring(_pos, open < 0 ? source.length : open);
      final int line = _line;
      _line += '\n'.allMatches(text).length;
      if (_trim) text = text.trimLeft();
      _trim = false;
      if (open < 0) {
        if (text != '') out.add(TextNode(line, text));
        _pos = source.length;
        return null;
      }
      _pos = open + 2;
      if (source.startsWith('-', _pos) &&
          _pos + 1 < source.length &&
          _spaces.contains(source[_pos + 1])) {
        _pos += 2;
        if (source[_pos - 1] == '\n') _line++;
        text = text.trimRight();
      }
      if (text != '') out.add(TextNode(line, text));
      if (source.startsWith('/*', _pos)) {
        _comment();
        continue;
      }
      _lexAction();
      final String? keyword = _action(out, top);
      if (keyword != null) return keyword;
    }
  }

  void _comment() {
    final int end = source.indexOf('*/', _pos);
    if (end < 0) _fail('unclosed comment');
    _line += '\n'.allMatches(source.substring(_pos, end)).length;
    _pos = end + 2;
    if (!_closeAction()) _fail('comment ends before closing delimiter');
  }

  /// Reads `}}` or ` -}}`.
  bool _closeAction() {
    final Match? m = _trimClose.matchAsPrefix(source, _pos);
    if (m != null) {
      if (m[0]!.startsWith('\n')) _line++;
      _pos = m.end;
      return _trim = true;
    }
    if (!source.startsWith('}}', _pos)) return false;
    _pos += 2;
    return true;
  }

  static final RegExp _trimClose = RegExp(r'[ \t\r\n]-\}\}');
  static final RegExp _word = RegExp(r'[\p{L}\p{Nd}_]+', unicode: true);
  static final RegExp _number = RegExp(
    r'[+-]?(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+'
    r'|(?:\d[\d_]*)?\.?\d[\d_]*(?:[eE][+-]?\d+)?\.?)',
  );

  void _lexAction() {
    final List<_Token> out = <_Token>[];
    int depth = 0;
    void add(_T type, String text) => out.add((type, text, _line));
    while (true) {
      if (_closeAction()) {
        if (depth > 0) _fail('unclosed left paren');
        break;
      }
      if (_pos >= source.length) _fail('unclosed action');
      final String c = source[_pos];
      if (_spaces.contains(c)) {
        add(_T.space, c);
        while (_pos < source.length && _spaces.contains(source[_pos])) {
          if (_trimClose.matchAsPrefix(source, _pos) != null) break;
          if (source[_pos] == '\n') _line++;
          _pos++;
        }
        continue;
      }
      final String next = _pos + 1 < source.length ? source[_pos + 1] : '';
      final bool digit = next != '' && '0123456789'.contains(next);
      switch (c) {
        case '"' || '`' || "'":
          _quoted(c, out);
        case '(':
          depth++;
          _pos++;
          add(_T.left, c);
        case ')':
          if (depth-- == 0) _fail('unexpected right paren');
          _pos++;
          add(_T.right, c);
        case '|':
          _pos++;
          add(_T.pipe, c);
        case ',':
          _pos++;
          add(_T.comma, c);
        case '=':
          _pos++;
          add(_T.assign, c);
        case ':':
          if (next != '=') _fail('expected :=');
          _pos += 2;
          add(_T.declare, ':=');
        case r'$':
          final Match? m = _word.matchAsPrefix(source, _pos + 1);
          add(_T.variable, '\$${m?[0] ?? ''}');
          _pos = m?.end ?? _pos + 1;
          _checkEnd();
        case '.' when !digit:
          final Match? m = _word.matchAsPrefix(source, _pos + 1);
          if (m == null) {
            _pos++;
            add(_T.dot, '.');
          } else {
            _pos = m.end;
            add(_T.field, m[0]!);
            _checkEnd();
          }
        case _ when digit && '+-.'.contains(c) || '0123456789'.contains(c):
          final Match? m = _number.matchAsPrefix(source, _pos);
          if (m == null) _fail('bad number syntax: "$c"');
          _pos = m.end;
          if (_word.matchAsPrefix(source, _pos) != null) {
            _fail('bad number syntax: "${m[0]}${source[_pos]}"');
          }
          add(_T.number, m[0]!.replaceAll('_', ''));
        default:
          final Match? m = _word.matchAsPrefix(source, _pos);
          if (m == null) {
            final int rune = source.substring(_pos).runes.first;
            final String code = rune.toRadixString(16).toUpperCase();
            _fail(
              "unexpected U+${code.padLeft(4, '0')} "
              "'${String.fromCharCode(rune)}' in command",
            );
          }
          _pos = m.end;
          add(_T.ident, m[0]!);
          _checkEnd();
      }
    }
    _tokens = out;
    _i = 0;
  }

  /// A name must end with a space or one of `.,|:()` or the end of the action.
  void _checkEnd() {
    if (_pos >= source.length || source.startsWith('}}', _pos)) return;
    if (!' \t\r\n.,|:()'.contains(source[_pos])) {
      _fail('bad character ${source[_pos]}');
    }
  }

  void _quoted(String q, List<_Token> out) {
    final int line = _line, start = ++_pos;
    while (true) {
      if (_pos >= source.length || q != '`' && source[_pos] == '\n') {
        _fail(
          q == '"'
              ? 'unterminated quoted string'
              : q == '`'
              ? 'unterminated raw quoted string'
              : 'unterminated character constant',
        );
      }
      if (source[_pos] == '\n') _line++;
      if (source[_pos] == q) break;
      _pos += q != '`' && source[_pos] == r'\' ? 2 : 1;
    }
    final String raw = source.substring(start, _pos++);
    if (q == '`') {
      out.add((_T.string, raw, line));
      return;
    }
    final String text = _unquote(raw);
    if (q == "'" && text.runes.length != 1) {
      _fail("malformed character constant: '$raw'");
    }
    out.add((q == '"' ? _T.string : _T.char, text, line));
  }

  static final RegExp _escape = RegExp(
    r'''\\(?:x([0-9a-fA-F]{2})|u([0-9a-fA-F]{4})|U([0-9a-fA-F]{8})|([0-7]{3})|([\s\S]))''',
  );

  String _unquote(String s) {
    if (!s.contains(r'\')) return s;
    return s.replaceAllMapped(_escape, (Match m) {
      final String? hex = m[1] ?? m[2] ?? m[3];
      if (hex != null) return String.fromCharCode(int.parse(hex, radix: 16));
      if (m[4] != null) return String.fromCharCode(int.parse(m[4]!, radix: 8));
      return switch (m[5]!) {
        'a' => '\x07',
        'b' => '\b',
        'f' => '\f',
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        'v' => '\v',
        r'\' => r'\',
        "'" => "'",
        '"' => '"',
        _ => _fail('invalid syntax'),
      };
    });
  }

  // ---- actions ----

  _Token get _peek => _i < _tokens.length ? _tokens[_i] : (_T.end, '', _line);

  _Token _peekNonSpace() {
    while (_peek.$1 == _T.space) {
      _i++;
    }
    return _peek;
  }

  _Token _take() {
    final _Token t = _peekNonSpace();
    _i++;
    return t;
  }

  void _expectEnd(String context) {
    final _Token t = _peekNonSpace();
    if (t.$1 != _T.end) _fail('unexpected <${t.$2}> in $context', t.$3);
  }

  String? _action(List<Node> out, bool top) {
    final (_T type, String word, int line) = _peekNonSpace();
    if (type == _T.ident) {
      switch (word) {
        case 'end':
          _i++;
          _expectEnd('end');
          return 'end';
        case 'else':
          _i++;
          return 'else';
        case 'if':
          _i++;
          out.add(_branch(line, BranchKind.ifKind));
          return null;
        case 'range':
          _i++;
          out.add(_branch(line, BranchKind.range));
          return null;
        case 'with':
          _i++;
          out.add(_branch(line, BranchKind.withKind));
          return null;
        case 'break' || 'continue' when !isFunction(word):
          _i++;
          _expectEnd(word);
          if (_rangeDepth == 0) _fail('{{$word}} outside {{range}}');
          out.add(JumpNode(line, word == 'break'));
          return null;
        case 'template':
          _i++;
          final String name = _templateName('template clause');
          final bool bare = _peekNonSpace().$1 == _T.end;
          out.add(
            TemplateNode(line, name, bare ? null : _pipeline('template clause')),
          );
          return null;
        case 'define':
          if (!top) _fail('unexpected {{define}}');
          _i++;
          final String name = _templateName('define clause');
          _expectEnd('define clause');
          _add(name, _body(<String>[r'$'], 'define clause'));
          return null;
        case 'block':
          _i++;
          final String name = _templateName('block clause');
          final Pipe pipe = _pipeline('block clause');
          _add(name, _body(<String>[r'$'], 'block clause'));
          out.add(TemplateNode(line, name, pipe));
          return null;
      }
    }
    out.add(ActionNode(line, _pipeline('command')));
    return null;
  }

  List<Node> _body(List<String> vars, String context) {
    final List<String> outer = _vars;
    final int depth = _rangeDepth;
    _vars = vars;
    _rangeDepth = 0;
    final (List<Node> nodes, String end) = _list();
    if (end != 'end') _fail('unexpected {{$end}} in $context');
    _vars = outer;
    _rangeDepth = depth;
    return nodes;
  }

  String _templateName(String context) {
    final (_T type, String text, int line) = _take();
    if (type != _T.string) _fail('unexpected "$text" in $context', line);
    return text;
  }

  BranchNode _branch(int line, BranchKind kind) {
    final int vars = _vars.length;
    final String word = BranchNode(line, kind, _noPipe, _noNodes, null).keyword;
    final Pipe pipe = _pipeline(word, range: kind == BranchKind.range);
    if (kind == BranchKind.range) _rangeDepth++;
    final (List<Node> list, String end) = _list();
    if (kind == BranchKind.range) _rangeDepth--;
    List<Node>? elseList;
    if (end == 'else') {
      final (_T type, String next, int at) = _peekNonSpace();
      if (type == _T.ident &&
          (next == 'if' && kind == BranchKind.ifKind ||
              next == 'with' && kind == BranchKind.withKind)) {
        // {{else if}} is a nested branch that ends at the same {{end}}
        _i++;
        elseList = <Node>[_branch(at, kind)];
      } else {
        _expectEnd('else');
        final (List<Node> nodes, String last) = _list();
        if (last != 'end') _fail('expected end; found {{else}}');
        elseList = nodes;
      }
    }
    _vars.length = vars;
    return BranchNode(line, kind, pipe, list, elseList);
  }

  static final Pipe _noPipe = Pipe(const <String>[], false, <List<Expr>>[]);
  static const List<Node> _noNodes = <Node>[];

  Pipe _pipeline(String context, {bool range = false, _T end = _T.end}) {
    final List<String> decl = <String>[];
    bool isAssign = false;
    final int start = _i;
    // $x := ..., $x = ... or, in a range, $i, $e := ...
    while (_peekNonSpace().$1 == _T.variable) {
      final String name = _take().$2;
      final _T next = _peekNonSpace().$1;
      if (next == _T.comma && range && decl.isEmpty) {
        _i++;
        decl.add(name);
        if (_peekNonSpace().$1 != _T.variable) {
          _fail('range can only initialize variables');
        }
        continue;
      }
      if (next == _T.declare || next == _T.assign) {
        _i++;
        decl.add(name);
        isAssign = next == _T.assign;
        if (isAssign) {
          decl.forEach(_checkVar);
        }
        break;
      }
      if (next == _T.comma) _fail('too many declarations in $context');
      decl.clear();
      _i = start;
      break;
    }

    final List<List<Expr>> cmds = <List<Expr>>[];
    while (true) {
      final (_T type, String text, int line) = _peekNonSpace();
      if (type == end) {
        if (end == _T.right) _i++;
        break;
      }
      if (type == _T.end || type == _T.right) {
        _fail('unexpected "$text" in $context', line);
      }
      cmds.add(_command(context));
    }
    if (cmds.isEmpty) _fail('missing value for $context');
    for (int i = 1; i < cmds.length; i++) {
      final Expr first = cmds[i].first;
      if (first is DotExpr || first is ValueExpr) {
        _fail('non executable command in pipeline stage ${i + 1}');
      }
    }
    if (!isAssign) _vars.addAll(decl);
    return Pipe(decl, isAssign, cmds);
  }

  List<Expr> _command(String context) {
    final List<Expr> args = <Expr>[];
    while (true) {
      _peekNonSpace();
      final Expr? arg = _operand();
      if (arg != null) args.add(arg);
      final (_T type, String text, int line) = _peek;
      if (type == _T.space) continue;
      if (type == _T.pipe) {
        _i++;
        final _T after = _peekNonSpace().$1;
        if (after == _T.end || after == _T.right) {
          _fail('missing value for $context');
        }
      } else if (type != _T.end && type != _T.right) {
        _fail('unexpected <$text> in operand', line);
      }
      break;
    }
    if (args.isEmpty) _fail('empty command');
    return args;
  }

  Expr? _operand() {
    final Expr? term = _term();
    if (term == null || _peek.$1 != _T.field) return term;
    final List<String> names = <String>[
      if (term is FieldExpr) ...term.names,
    ];
    while (_peek.$1 == _T.field) {
      names.add(_peek.$2);
      _i++;
    }
    if (term is ValueExpr) {
      _fail('unexpected . after term "$term"');
    }
    if (term is DotExpr) _fail('unexpected . after term "."');
    return FieldExpr(term is FieldExpr ? term.target : term, names);
  }

  void _checkVar(String name) {
    if (!_vars.contains(name)) _fail('undefined variable "$name"');
  }

  Expr? _term() {
    final (_T type, String text, int line) = _peek;
    switch (type) {
      case _T.ident:
        _i++;
        if (text == 'true') return const ValueExpr(true);
        if (text == 'false') return const ValueExpr(false);
        if (text == 'nil') return const ValueExpr(null);
        if (!isFunction(text)) _fail('function "$text" not defined', line);
        return IdentExpr(text);
      case _T.dot:
        _i++;
        return const DotExpr();
      case _T.variable:
        _i++;
        _checkVar(text);
        return VariableExpr(text);
      case _T.field:
        _i++;
        return FieldExpr(null, <String>[text]);
      case _T.string:
        _i++;
        return ValueExpr(text);
      case _T.char:
        _i++;
        return ValueExpr(text.runes.first);
      case _T.number:
        _i++;
        return ValueExpr(_parseNumber(text, line));
      case _T.left:
        _i++;
        return PipeExpr(_pipeline('parenthesized pipeline', end: _T.right));
      default:
        return null;
    }
  }

  Object _parseNumber(String text, int line) {
    final String t = text.startsWith('+') ? text.substring(1) : text;
    final bool negative = t.startsWith('-');
    final String digits = (negative ? t.substring(1) : t).toLowerCase();
    int? value;
    if (digits.startsWith('0b')) {
      value = int.tryParse(digits.substring(2), radix: 2);
    } else if (digits.startsWith('0o')) {
      value = int.tryParse(digits.substring(2), radix: 8);
    } else if (RegExp(r'^0\d+$').hasMatch(digits)) {
      value = int.tryParse(digits, radix: 8);
    } else {
      value = int.tryParse(digits);
    }
    if (value != null) return negative ? -value : value;
    return double.tryParse(t.endsWith('.') ? '${t}0' : t) ??
        _fail('illegal number syntax: "$text"', line);
  }
}
