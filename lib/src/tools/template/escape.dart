// No upstream file: the contextual escaping of Go's html/template. It finds out
// where in the HTML each action is (text, attribute, URL, script, style) and adds
// the escapers of that place. Copyright 2011 The Go Authors. BSD licence.
import 'dart:convert';

import '../html_entities.dart';
import 'exec.dart' show HTML, sprint;
import 'parse.dart';

enum _State {
  text, tag, attrName, afterName, beforeValue, htmlCmt, rcdata, attr, url, //
  srcset, js, jsDqStr, jsSqStr, jsTmplLit, jsRegexp, jsBlockCmt, jsLineCmt, //
  jsHtmlOpenCmt, jsHtmlCloseCmt, css, cssDqStr, cssSqStr, cssDqUrl, //
  cssSqUrl, cssUrl, cssBlockCmt, cssLineCmt, error, metaContent, //
  metaContentUrl, dead,
}

enum _Delim { none, doubleQuote, singleQuote, spaceOrTagEnd }

enum _UrlPart { none, preQuery, queryOrFrag, unknown }

enum _JsCtx { regexp, divOp, unknown }

enum _Element { none, script, style, textarea, title, meta }

enum _Attr { none, script, scriptType, style, url, srcset, metaContent }

const Set<_State> _comments = <_State>{
  _State.htmlCmt, _State.jsBlockCmt, _State.jsLineCmt, _State.jsHtmlOpenCmt, //
  _State.jsHtmlCloseCmt, _State.cssBlockCmt, _State.cssLineCmt,
};
const Set<_State> _inTag = <_State>{
  _State.tag, _State.attrName, _State.afterName, _State.beforeValue, //
  _State.attr,
};
const Set<_State> _inScriptLiteral = <_State>{
  _State.jsDqStr, _State.jsSqStr, _State.jsTmplLit, _State.jsRegexp, //
};

/// The state of the HTML parser at one place of a template.
class _Ctx {
  const _Ctx(
    this.state, {
    this.delim = _Delim.none,
    this.urlPart = _UrlPart.none,
    this.jsCtx = _JsCtx.regexp,
    this.jsBraceDepth = const <int>[],
    this.attr = _Attr.none,
    this.element = _Element.none,
    this.error,
  });

  const _Ctx.fail(String this.error)
    : state = _State.error,
      delim = _Delim.none,
      urlPart = _UrlPart.none,
      jsCtx = _JsCtx.regexp,
      jsBraceDepth = const <int>[],
      attr = _Attr.none,
      element = _Element.none;

  final _State state;
  final _Delim delim;
  final _UrlPart urlPart;
  final _JsCtx jsCtx;
  final List<int> jsBraceDepth;
  final _Attr attr;
  final _Element element;
  final String? error;

  _Ctx to({
    _State? state,
    _Delim? delim,
    _UrlPart? urlPart,
    _JsCtx? jsCtx,
    List<int>? jsBraceDepth,
    _Attr? attr,
    _Element? element,
  }) => _Ctx(
    state ?? this.state,
    delim: delim ?? this.delim,
    urlPart: urlPart ?? this.urlPart,
    jsCtx: jsCtx ?? this.jsCtx,
    jsBraceDepth: jsBraceDepth ?? this.jsBraceDepth,
    attr: attr ?? this.attr,
    element: element ?? this.element,
    error: error,
  );

  String get _key =>
      '${state.name}_${delim.name}_${urlPart.name}_${jsCtx.name}_'
      '${jsBraceDepth.join('.')}_${attr.name}_${element.name}';

  bool same(_Ctx o) => _key == o._key && error == o.error;

  /// The name of the copy of [name] that is called in this context.
  String mangle(String name) =>
      state == _State.text ? name : '$name\$htmltemplate_$_key';

  @override
  String toString() => '{$_key}';
}

typedef _Step = (_Ctx, int);

class _RangeContext {
  _RangeContext(this.outer);
  final _RangeContext? outer;
  final List<_Ctx> jumps = <_Ctx>[];
}

/// The changes that one walk over the templates found.
class _Edits {
  final Map<String, _Ctx> output = <String, _Ctx>{};
  final Map<String, List<Node>> derived = <String, List<Node>>{};
  final Set<String> called = <String>{};
  final Map<ActionNode, List<String>> actions = <ActionNode, List<String>>{};
  final Map<TemplateNode, String> templates = <TemplateNode, String>{};
  final Map<TextNode, String> texts = <TextNode, String>{};

  void addAll(_Edits o) {
    output.addAll(o.output);
    derived.addAll(o.derived);
    called.addAll(o.called);
    actions.addAll(o.actions);
    templates.addAll(o.templates);
    texts.addAll(o.texts);
  }
}

/// Adds the escapers to the templates of [set].
class Escaper {
  Escaper(this.set);

  final Map<String, List<Node>> set;
  _Edits _e = _Edits();
  _RangeContext? _range;
  String _current = '';

  /// Escapes the template [name] and all templates that it calls.
  void escapeTemplate(String name) {
    final List<Node>? body = set[name];
    if (body == null || body.isEmpty) {
      throw TemplateException(
        'template: "$name" is an incomplete or empty template',
      );
    }
    _current = name;
    final (_Ctx c, _) = _tree(const _Ctx(_State.text), name, 0);
    if (c.state == _State.error) {
      throw TemplateException('html/template:$_current${c.error}');
    }
    if (c.state != _State.text) {
      throw TemplateException(
        'html/template: ends in a non-text context: $c',
      );
    }
    set.addAll(_e.derived);
    _e.actions.forEach((ActionNode n, List<String> s) => _ensure(n.pipe, s));
    _e.templates.forEach((TemplateNode n, String s) => n.name = s);
    _e.texts.forEach((TextNode n, String s) => n.text = s);
  }

  static _Ctx _fail(int line, String message) => _Ctx.fail(':$line: $message');

  _Ctx _node(_Ctx c, Node n) {
    switch (n) {
      case ActionNode():
        return _action(c, n);
      case JumpNode():
        _range!.jumps.add(c);
        return const _Ctx(_State.dead);
      case BranchNode():
        return _branch(c, n);
      case TemplateNode():
        final (_Ctx out, String name) = _tree(c, n.name, n.line);
        if (name != n.name) _e.templates[n] = name;
        return out;
      case TextNode():
        return _text(c, n);
    }
  }

  _Ctx _list(_Ctx c, List<Node>? nodes) {
    if (nodes == null) return c;
    for (final Node n in nodes) {
      c = _node(c, n);
      if (c.state == _State.dead) break;
    }
    return c;
  }

  /// Walks [nodes] and keeps the edits only when [filter] says so.
  (_Ctx, bool) _conditionally(
    _Ctx c,
    List<Node> nodes, [
    bool Function(_Edits e, _Ctx c)? filter,
  ]) {
    final _Edits outer = _e;
    _e = _Edits()
      ..output.addAll(outer.output)
      ..derived.addAll(outer.derived);
    final _Ctx out = _list(c, nodes);
    final _Edits inner = _e;
    _e = outer;
    final bool ok = filter != null && filter(inner, out);
    if (ok) outer.addAll(inner);
    return (out, ok);
  }

  _Ctx _branch(_Ctx c, BranchNode n) {
    final bool range = n.kind == BranchKind.range;
    final String word = n.keyword;
    _Ctx c0;
    if (!range) {
      c0 = _list(c, n.list);
    } else {
      _Ctx jumps(_Ctx c0) {
        for (final _Ctx j in _range!.jumps) {
          c0 = _join(c0, j, n.line, word);
          if (c0.state == _State.error) break;
        }
        return c0;
      }

      final _RangeContext? outer = _range;
      _range = _RangeContext(outer);
      c0 = _list(c, n.list);
      if (c0.state != _State.error) c0 = jumps(c0);
      if (c0.state == _State.error) {
        _range = outer;
        return c0;
      }
      // the "true" branch of a range can run again, so the body must also work
      // in the context that it ends in
      _range = _RangeContext(outer);
      final (_Ctx c1, _) = _conditionally(c0, n.list);
      c0 = _join(c0, c1, n.line, word);
      if (c0.state != _State.error) c0 = jumps(c0);
      _range = outer;
      if (c0.state == _State.error) return c0;
    }
    return _join(c0, _list(c, n.elseList), n.line, word);
  }

  static _Ctx _nudge(_Ctx c) => switch (c.state) {
    // in `<foo {{.}}`, the action should emit an attribute
    _State.tag => c.to(state: _State.attrName),
    // in `<foo bar={{.}}`, the action is an undelimited value
    _State.beforeValue => c.to(
      state: _attrStart(c.attr),
      delim: _Delim.spaceOrTagEnd,
      attr: _Attr.none,
    ),
    // in `<foo bar {{.}}`, the action is an attribute name
    _State.afterName => c.to(state: _State.attrName, attr: _Attr.none),
    _ => c,
  };

  static _Ctx _join(_Ctx a, _Ctx b, int line, String word) {
    if (a.state == _State.error || b.state == _State.dead) return a;
    if (b.state == _State.error || a.state == _State.dead) return b;
    if (a.same(b)) return a;
    if (a.to(urlPart: b.urlPart).same(b)) {
      return a.to(urlPart: _UrlPart.unknown);
    }
    if (a.to(jsCtx: b.jsCtx).same(b)) return a.to(jsCtx: _JsCtx.unknown);
    // allow a nudged context to join with an unnudged one:
    // <p title={{if .C}}{{.}}{{end}}
    final _Ctx c = _nudge(a), d = _nudge(b);
    if (!(c.same(a) && d.same(b))) {
      final _Ctx e = _join(c, d, line, word);
      if (e.state != _State.error) return e;
    }
    return _fail(line, '{{$word}} branches end in different contexts: $a, $b');
  }

  (_Ctx, String) _tree(_Ctx c, String name, int line) {
    final String mangled = c.mangle(name);
    _e.called.add(mangled);
    final _Ctx? known = _e.output[mangled];
    if (known != null) return (known, mangled);
    List<Node>? body = set[name] ?? _e.derived[name];
    if (body == null) {
      return (_fail(line, 'no such template "$name"'), mangled);
    }
    if (mangled != name) {
      body = set[mangled] ??
          _e.derived.putIfAbsent(mangled, () => copyNodes(body!));
    }

    _Ctx start = c;
    for (int attempt = 0; attempt < 2; attempt++) {
      // a recursive call assumes that the template ends where it starts
      _e.output[mangled] = start;
      final (_Ctx out, bool ok) = _conditionally(c, body, (_Edits e, _Ctx c1) {
        if (c1.state == _State.error) return false;
        return !e.called.contains(mangled) || start.same(c1);
      });
      if (ok || out.state == _State.error) return (out, mangled);
      start = out;
    }
    return (
      _fail(line, 'cannot compute output context for template $name'),
      mangled,
    );
  }

  // ---- actions ----

  _Ctx _action(_Ctx c, ActionNode n) {
    if (n.pipe.decl.isNotEmpty) return c; // a local variable assignment
    c = _nudge(c);
    final List<List<Expr>> cmds = n.pipe.cmds;
    for (int i = 0; i < cmds.length; i++) {
      final Expr first = cmds[i].first;
      if (first is IdentExpr && _predefined.contains(first.name)) {
        if (i < cmds.length - 1 ||
            c.state == _State.attr &&
                c.delim == _Delim.spaceOrTagEnd &&
                first.name == 'html') {
          return _fail(
            n.line,
            'predefined escaper "${first.name}" disallowed in template',
          );
        }
      }
    }
    final List<String> s = <String>[];
    switch (c.state) {
      case _State.error:
        return c;
      case _State.url ||
          _State.cssDqStr ||
          _State.cssSqStr ||
          _State.cssDqUrl ||
          _State.cssSqUrl ||
          _State.cssUrl:
        switch (c.urlPart) {
          case _UrlPart.none || _UrlPart.preQuery:
            if (c.urlPart == _UrlPart.none) s.add('_urlfilter');
            final bool css =
                c.state == _State.cssDqStr || c.state == _State.cssSqStr;
            s.add(css ? '_cssescaper' : '_urlnormalizer');
          case _UrlPart.queryOrFrag:
            s.add('_urlescaper');
          case _UrlPart.unknown:
            return _fail(
              n.line,
              '{{...}} appears in an ambiguous context within a URL',
            );
        }
      case _State.metaContentUrl:
        s.add('_urlfilter');
      case _State.js:
        s.add('_jsvalescaper');
        // a slash after a value starts a div operator
        c = c.to(jsCtx: _JsCtx.divOp);
      case _State.jsDqStr || _State.jsSqStr:
        s.add('_jsstrescaper');
      case _State.jsTmplLit:
        s.add('_jstmpllitescaper');
      case _State.jsRegexp:
        s.add('_jsregexpescaper');
      case _State.css:
        s.add('_cssvaluefilter');
      case _State.text:
        s.add('_htmlescaper');
      case _State.rcdata:
        s.add('_rcdataescaper');
      case _State.attr || _State.metaContent:
        break; // handled below by the delimiter
      case _State.attrName || _State.tag:
        c = c.to(state: _State.attrName);
        s.add('_htmlnamefilter');
      case _State.srcset:
        s.add('_srcsetescaper');
      default:
        if (!_comments.contains(c.state)) {
          return _fail(n.line, 'unexpected state ${c.state.name}');
        }
        s.add('_commentescaper');
    }
    switch (c.delim) {
      case _Delim.none:
        break;
      case _Delim.spaceOrTagEnd:
        s.add('_nospaceescaper');
      default:
        s.add('_attrescaper');
    }
    _e.actions[n] = s;
    return c;
  }

  static const Set<String> _predefined = <String>{'html', 'urlquery'};

  /// The escapers that do the same as a predefined one.
  static const Map<String, String> _equal = <String, String>{
    '_attrescaper': 'html',
    '_htmlescaper': 'html',
    '_rcdataescaper': 'html',
    '_urlescaper': 'urlquery',
    '_urlnormalizer': 'urlquery',
  };

  /// The escapers that are not needed after the key.
  static const Map<String, Set<String>> _redundant = <String, Set<String>>{
    '_commentescaper': <String>{'_attrescaper', '_htmlescaper'},
    '_cssescaper': <String>{'_attrescaper'},
    '_jsregexpescaper': <String>{'_attrescaper'},
    '_jsstrescaper': <String>{'_attrescaper'},
    '_jstmpllitescaper': <String>{'_attrescaper'},
    '_urlescaper': <String>{'_urlnormalizer'},
  };

  static String _normal(String name) => _equal[name] ?? name;

  /// Adds the [names] to the end of the pipeline, without the ones that the
  /// template already has.
  static void _ensure(Pipe pipe, List<String> names) {
    if (names.isEmpty) return;
    final List<List<Expr>> cmds = pipe.cmds;
    final Expr last = cmds.last.first;
    if (last is IdentExpr && _predefined.contains(last.name)) {
      if (cmds.length == 1 && cmds.last.length > 1) {
        // {{html .X .Y}} becomes {{_eval_args_ .X .Y | html}}
        cmds
          ..last = <Expr>[const IdentExpr('_eval_args_'), ...cmds.last.skip(1)]
          ..add(<Expr>[last]);
      }
      bool dup = false;
      for (int i = 0; i < names.length; i++) {
        if (_normal(names[i]) == _normal(last.name)) {
          names[i] = last.name;
          dup = true;
        }
      }
      if (dup) cmds.removeLast();
    }
    final Set<String> used = <String>{
      for (final List<Expr> c in cmds)
        if (c.first case final IdentExpr f) _normal(f.name),
    };
    for (final String name in names) {
      if (used.contains(_normal(name))) continue;
      final Expr? before = cmds.isEmpty ? null : cmds.last.first;
      if (before is IdentExpr &&
          (_redundant[before.name]?.contains(name) ?? false)) {
        continue;
      }
      cmds.add(<Expr>[IdentExpr(name)]);
    }
  }

  // ---- text ----

  _Ctx _text(_Ctx c, TextNode n) {
    final String s = n.text;
    final StringBuffer b = StringBuffer();
    int written = 0, i = 0;
    while (i != s.length) {
      final (_Ctx c1, int read) = _afterText(c, s.substring(i), n.line);
      final int i1 = i + read;
      final bool comment =
          _comments.contains(c.state) && c.delim == _Delim.none;
      if (c.state == _State.text || c.state == _State.rcdata) {
        int end = i1;
        if (c1.state != c.state) {
          final int lt = end == i ? -1 : s.lastIndexOf('<', end - 1);
          if (lt >= i) end = lt;
        }
        for (int j = s.indexOf('<', i); j >= 0 && j < end;) {
          if (!_startsFold(s, j, '<!DOCTYPE')) {
            b
              ..write(s.substring(written, j))
              ..write('&lt;');
            written = j + 1;
          }
          j = s.indexOf('<', j + 1);
        }
      } else if (comment) {
        if (c.state == _State.jsBlockCmt) {
          // a block comment with a line end counts as a line end
          final bool lines = s
              .substring(written, i1)
              .contains(RegExp('[\n\r\u2028\u2029]'));
          b.write(lines ? '\n' : ' ');
        } else if (c.state == _State.cssBlockCmt) {
          b.write(' ');
        }
        written = i1;
      }
      if (c.state != c1.state &&
          _comments.contains(c1.state) &&
          c1.delim == _Delim.none) {
        // the written part stops before the comment starts
        int cs = i1 - 2;
        if (c1.state == _State.htmlCmt || c1.state == _State.jsHtmlOpenCmt) {
          cs -= 2;
        } else if (c1.state == _State.jsHtmlCloseCmt) {
          cs -= 1;
        }
        b.write(s.substring(written, cs));
        written = i1;
      }
      if (_inScriptLiteral.contains(c.state)) {
        final String part = s.substring(i, i1);
        if (_scriptTag.hasMatch(part)) {
          b
            ..write(s.substring(written, i))
            ..write(
              part.replaceAllMapped(_scriptTag, (Match m) => '\\x3C${m[1]}'),
            );
          written = i1;
        }
      }
      if (i == i1 && c.state == c1.state) {
        return _fail(n.line, 'infinite loop from $c to $c1');
      }
      c = c1;
      i = i1;
    }
    if (written != 0 && c.state != _State.error) {
      if (!_comments.contains(c.state) || c.delim != _Delim.none) {
        b.write(s.substring(written));
      }
      _e.texts[n] = b.toString();
    }
    return c;
  }

  static final RegExp _scriptTag = RegExp(
    '<(script|/script|!--)',
    caseSensitive: false,
  );

  static _Step _afterText(_Ctx c, String s, int line) {
    _Ctx at(_Ctx c) => c.state == _State.error && !c.error!.startsWith(':')
        ? _fail(line, c.error!)
        : c;

    if (c.delim == _Delim.none) {
      final (_Ctx c1, int i) = _tSpecialTagEnd(c, s);
      if (i == 0) return (c1, 0); // a special end tag closes the element
      // consider all content up to any end tag
      final (_Ctx c2, int n) = _transition(c, s.substring(0, i));
      return (at(c2), n);
    }

    // we are at the beginning of an attribute value
    int i = _delimEnd(c.delim, s);
    if (i < 0) i = s.length;
    if (c.delim == _Delim.spaceOrTagEnd) {
      final int j = s.substring(0, i).indexOf(RegExp('["\'<=`]'));
      if (j >= 0) {
        return (
          _fail(line, '"${s[j]}" in unquoted attr: "${s.substring(0, i)}"'),
          s.length,
        );
      }
    }
    if (i == s.length) {
      // remain inside the attribute, decode the value so non-HTML rules can
      // easily handle <button onclick="alert(&quot;Hi!&quot;)">
      for (String u = unescapeHtml(s); u != '';) {
        final (_Ctx c1, int i1) = _transition(c, u);
        c = c1;
        u = u.substring(i1);
      }
      return (at(c), s.length);
    }

    _Element element = c.element;
    // if this is a non-JS "type" attribute inside "script" tag, do not treat
    // the contents as JS
    if (c.state == _State.attr &&
        c.element == _Element.script &&
        c.attr == _Attr.scriptType &&
        !_isJsType(s.substring(0, i))) {
      element = _Element.none;
    }
    if (c.delim != _Delim.spaceOrTagEnd) i++; // consume any quote
    // on exiting an attribute, we discard all state information except the
    // state and element
    return (_Ctx(_State.tag, element: element), i);
  }
}

int _delimEnd(_Delim d, String s) => switch (d) {
  _Delim.doubleQuote => s.indexOf('"'),
  _Delim.singleQuote => s.indexOf("'"),
  _ => s.indexOf(RegExp('[ \t\n\f\r>]')),
};

bool _startsFold(String s, int at, String part) =>
    at + part.length <= s.length &&
    s.substring(at, at + part.length).toUpperCase() == part.toUpperCase();

// ---------------------------------------------------------------------------
// transitions
// ---------------------------------------------------------------------------

_Step _transition(_Ctx c, String s) => switch (c.state) {
  _State.text => _tText(c, s),
  _State.tag => _tTag(c, s),
  _State.attrName => _tAttrName(c, s),
  _State.afterName => _tAfterName(c, s),
  _State.beforeValue => _tBeforeValue(c, s),
  _State.htmlCmt => _tHtmlCmt(c, s),
  _State.rcdata => _tSpecialTagEnd(c, s),
  _State.url || _State.srcset => _tUrl(c, s),
  _State.metaContent => _tMetaContent(c, s),
  _State.metaContentUrl => _tMetaContentUrl(c, s),
  _State.js => _tJs(c, s),
  _State.jsDqStr || _State.jsSqStr || _State.jsRegexp => _tJsDelimited(c, s),
  _State.jsTmplLit => _tJsTmpl(c, s),
  _State.jsBlockCmt || _State.cssBlockCmt => _tBlockCmt(c, s),
  _State.jsLineCmt ||
  _State.jsHtmlOpenCmt ||
  _State.jsHtmlCloseCmt ||
  _State.cssLineCmt => _tLineCmt(c, s),
  _State.css => _tCss(c, s),
  _State.cssDqStr ||
  _State.cssSqStr ||
  _State.cssDqUrl ||
  _State.cssSqUrl ||
  _State.cssUrl => _tCssStr(c, s),
  _State.attr || _State.error || _State.dead => (c, s.length),
};

_State _attrStart(_Attr a) => switch (a) {
  _Attr.none || _Attr.scriptType => _State.attr,
  _Attr.script => _State.js,
  _Attr.style => _State.css,
  _Attr.url => _State.url,
  _Attr.srcset => _State.srcset,
  _Attr.metaContent => _State.metaContent,
};

int _eatSpace(String s, int i) {
  while (i < s.length && ' \t\n\f\r'.contains(s[i])) {
    i++;
  }
  return i;
}

/// The end of the attribute name, or -1 when it is not valid.
int _eatAttrName(String s, int i) {
  for (int j = i; j < s.length; j++) {
    if (' \t\n\f\r=>'.contains(s[j])) return j;
    if ('\'"<'.contains(s[j])) return -1;
  }
  return s.length;
}

final RegExp _tagName = RegExp('[A-Za-z](?:[A-Za-z0-9]|[:-][A-Za-z0-9])*');

const Map<String, _Element> _elements = <String, _Element>{
  'script': _Element.script,
  'style': _Element.style,
  'textarea': _Element.textarea,
  'title': _Element.title,
  'meta': _Element.meta,
};

_Step _tText(_Ctx c, String s) {
  int k = 0;
  while (true) {
    int i = s.indexOf('<', k);
    if (i < 0 || i + 1 == s.length) return (c, s.length);
    if (s.startsWith('<!--', i)) return (const _Ctx(_State.htmlCmt), i + 4);
    i++;
    bool end = false;
    if (s[i] == '/') {
      if (i + 1 == s.length) return (c, s.length);
      end = true;
      i++;
    }
    final Match? m = _tagName.matchAsPrefix(s, i);
    if (m != null) {
      final _Element e = end
          ? _Element.none
          : _elements[m[0]!.toLowerCase()] ?? _Element.none;
      return (_Ctx(_State.tag, element: e), m.end);
    }
    k = i;
  }
}

_Step _tTag(_Ctx c, String s) {
  final int i = _eatSpace(s, 0);
  if (i == s.length) return (c, s.length);
  if (s[i] == '>') {
    if (c.element == _Element.meta) return (const _Ctx(_State.text), i + 1);
    return (
      _Ctx(switch (c.element) {
        _Element.script => _State.js,
        _Element.style => _State.css,
        _Element.textarea || _Element.title => _State.rcdata,
        _ => _State.text,
      }, element: c.element),
      i + 1,
    );
  }
  final int j = _eatAttrName(s, i);
  if (j < 0) return (_Ctx.fail('quote or < in attribute name: "$s"'), s.length);
  if (i == j) {
    return (
      _Ctx.fail(
        'expected space, attr name, or end of tag, but got "${s.substring(i)}"',
      ),
      s.length,
    );
  }
  final String name = s.substring(i, j).toLowerCase();
  _Attr attr = _Attr.none;
  if (c.element == _Element.script && name == 'type') {
    attr = _Attr.scriptType;
  } else if (c.element == _Element.meta && name == 'content') {
    attr = _Attr.metaContent;
  } else {
    attr = switch (_attrType(name)) {
      _Type.url => _Attr.url,
      _Type.css => _Attr.style,
      _Type.js => _Attr.script,
      _Type.srcset => _Attr.srcset,
      _ => _Attr.none,
    };
  }
  return (
    _Ctx(
      j == s.length ? _State.attrName : _State.afterName,
      element: c.element,
      attr: attr,
    ),
    j,
  );
}

_Step _tAttrName(_Ctx c, String s) {
  final int i = _eatAttrName(s, 0);
  if (i < 0) return (_Ctx.fail('quote or < in attribute name: "$s"'), s.length);
  return (i == s.length ? c : c.to(state: _State.afterName), i);
}

_Step _tAfterName(_Ctx c, String s) {
  final int i = _eatSpace(s, 0);
  if (i == s.length) return (c, s.length);
  if (s[i] != '=') return (c.to(state: _State.tag), i);
  return (c.to(state: _State.beforeValue), i + 1);
}

_Step _tBeforeValue(_Ctx c, String s) {
  final int i = _eatSpace(s, 0);
  if (i == s.length) return (c, s.length);
  final _Delim delim = switch (s[i]) {
    "'" => _Delim.singleQuote,
    '"' => _Delim.doubleQuote,
    _ => _Delim.spaceOrTagEnd,
  };
  return (
    c.to(state: _attrStart(c.attr), delim: delim),
    delim == _Delim.spaceOrTagEnd ? i : i + 1,
  );
}

_Step _tHtmlCmt(_Ctx c, String s) {
  final int i = s.indexOf('-->');
  return i < 0 ? (c, s.length) : (const _Ctx(_State.text), i + 3);
}

/// Finds the end tag of a raw text or RCDATA element.
_Step _tSpecialTagEnd(_Ctx c, String s) {
  if (c.element != _Element.none) {
    // script end tags inside script literals are escaped later
    if (c.element == _Element.script &&
        (_inScriptLiteral.contains(c.state) || _comments.contains(c.state))) {
      return (c, s.length);
    }
    final String tag = c.element == _Element.meta ? '' : c.element.name;
    for (int i = s.indexOf('</'); i >= 0; i = s.indexOf('</', i + 2)) {
      final int end = i + 2 + tag.length;
      if (_startsFold(s, i + 2, tag) &&
          end < s.length &&
          '> \t\n\f/'.contains(s[end])) {
        return (const _Ctx(_State.text), i);
      }
    }
  }
  return (c, s.length);
}

_Step _tUrl(_Ctx c, String s) {
  if (s.contains('#') || s.contains('?')) {
    c = c.to(urlPart: _UrlPart.queryOrFrag);
  } else if (c.urlPart == _UrlPart.none && _eatSpace(s, 0) != s.length) {
    // a URL that starts with spaces is still at its start
    c = c.to(urlPart: _UrlPart.preQuery);
  }
  return (c, s.length);
}

_Step _tMetaContent(_Ctx c, String s) {
  for (int i = 0; i + 3 < s.length; i++) {
    if (_startsFold(s, i, 'url')) {
      final int j = _eatSpace(s, i + 3);
      if (j < s.length && s[j] == '=') {
        return (c.to(state: _State.metaContentUrl), j + 1);
      }
    }
  }
  return (c, s.length);
}

_Step _tMetaContentUrl(_Ctx c, String s) {
  final int i = s.indexOf(';');
  return i < 0
      ? (c, s.length)
      : (c.to(state: _State.metaContent), i + 1);
}

final RegExp _jsSpecial = RegExp('["`\'/{}<\\-#]');

_Step _tJs(_Ctx c, String s) {
  int i = s.indexOf(_jsSpecial);
  if (i < 0) return (c.to(jsCtx: _nextJsCtx(s, c.jsCtx)), s.length);
  c = c.to(jsCtx: _nextJsCtx(s.substring(0, i), c.jsCtx));
  switch (s[i]) {
    case '"':
      c = c.to(state: _State.jsDqStr, jsCtx: _JsCtx.regexp);
    case "'":
      c = c.to(state: _State.jsSqStr, jsCtx: _JsCtx.regexp);
    case '`':
      c = c.to(state: _State.jsTmplLit, jsCtx: _JsCtx.regexp);
    case '/':
      if (s.startsWith('//', i)) {
        c = c.to(state: _State.jsLineCmt);
        i++;
      } else if (s.startsWith('/*', i)) {
        c = c.to(state: _State.jsBlockCmt);
        i++;
      } else if (c.jsCtx == _JsCtx.regexp) {
        c = c.to(state: _State.jsRegexp);
      } else if (c.jsCtx == _JsCtx.divOp) {
        c = c.to(jsCtx: _JsCtx.regexp);
      } else {
        return (
          _Ctx.fail(
            "'/' could start a division or regexp: \"${s.substring(i)}\"",
          ),
          s.length,
        );
      }
    case '<':
      // JavaScript supports HTML style comments
      if (s.startsWith('<!--', i)) {
        c = c.to(state: _State.jsHtmlOpenCmt);
        i += 3;
      }
    case '-':
      if (s.startsWith('-->', i)) {
        c = c.to(state: _State.jsHtmlCloseCmt);
        i += 2;
      }
    case '#':
      if (s.startsWith('#!', i)) {
        c = c.to(state: _State.jsLineCmt);
        i++;
      }
    case '{':
      // only track braces inside of a template literal substitution
      final List<int> depth = c.jsBraceDepth;
      c = c.to(
        jsCtx: _JsCtx.regexp,
        jsBraceDepth: depth.isEmpty
            ? depth
            : <int>[...depth.take(depth.length - 1), depth.last + 1],
      );
    case '}':
      final List<int> depth = c.jsBraceDepth;
      if (depth.isEmpty) {
        c = c.to(jsCtx: _JsCtx.regexp);
      } else if (depth.last > 0) {
        c = c.to(
          jsCtx: _JsCtx.regexp,
          jsBraceDepth: <int>[...depth.take(depth.length - 1), depth.last - 1],
        );
      } else {
        c = c.to(
          state: _State.jsTmplLit,
          jsBraceDepth: depth.sublist(0, depth.length - 1),
        );
      }
  }
  return (c, i + 1);
}

_Step _tJsTmpl(_Ctx c, String s) {
  for (int i = 0; i < s.length; i++) {
    switch (s[i]) {
      case r'\':
        if (++i == s.length) return _partialEscape('JS', s);
      case r'$' when s.startsWith(r'${', i):
        return (
          c.to(
            state: _State.js,
            jsBraceDepth: <int>[...c.jsBraceDepth, 0],
          ),
          i + 2,
        );
      case '`':
        return (c.to(state: _State.js), i + 1);
    }
  }
  return (c, s.length);
}

_Step _partialEscape(String kind, String s) => (
  _Ctx.fail('unfinished escape sequence in $kind string: "$s"'),
  s.length,
);

_Step _tJsDelimited(_Ctx c, String s) {
  final String close = switch (c.state) {
    _State.jsDqStr => '"',
    _State.jsSqStr => "'",
    _ => '/',
  };
  final bool regexp = c.state == _State.jsRegexp;
  bool inCharset = false;
  for (int i = 0; i < s.length; i++) {
    final String ch = s[i];
    if (ch == r'\') {
      if (++i == s.length) return _partialEscape('JS', s);
    } else if (regexp && ch == '[') {
      inCharset = true;
    } else if (regexp && ch == ']') {
      inCharset = false;
    } else if (ch == close) {
      // </script in a regexp does not end it, it is escaped later
      if (regexp && i > 0 && _startsFold(s, i - 1, '</script')) {
        i++;
      } else if (!inCharset) {
        return (c.to(state: _State.js, jsCtx: _JsCtx.divOp), i + 1);
      }
    }
  }
  if (inCharset) {
    // this can be fixed by making context richer if interpolation into
    // charsets is desired
    return (_Ctx.fail('unfinished JS regexp charset: "$s"'), s.length);
  }
  return (c, s.length);
}

_Step _tBlockCmt(_Ctx c, String s) {
  final int i = s.indexOf('*/');
  if (i < 0) return (c, s.length);
  return (
    c.to(state: c.state == _State.jsBlockCmt ? _State.js : _State.css),
    i + 2,
  );
}

_Step _tLineCmt(_Ctx c, String s) {
  final bool css = c.state == _State.cssLineCmt;
  final int i = s.indexOf(RegExp(css ? '[\n\f\r]' : '[\n\r\u2028\u2029]'));
  if (i < 0) return (c, s.length);
  // the line end itself is not part of the comment
  return (c.to(state: css ? _State.css : _State.js), i);
}

_Step _tCss(_Ctx c, String s) {
  for (int i = 0; i < s.length; i++) {
    switch (s[i]) {
      case '(':
        // look for url to the left
        if (_endsWithUrl(s.substring(0, i))) {
          int j = _eatSpace(s, i + 1);
          _State state = _State.cssUrl;
          if (j != s.length && s[j] == '"') {
            state = _State.cssDqUrl;
            j++;
          } else if (j != s.length && s[j] == "'") {
            state = _State.cssSqUrl;
            j++;
          }
          return (c.to(state: state), j);
        }
      case '/':
        if (s.startsWith('//', i)) return (c.to(state: _State.cssLineCmt), i + 2);
        if (s.startsWith('/*', i)) {
          return (c.to(state: _State.cssBlockCmt), i + 2);
        }
      case '"':
        return (c.to(state: _State.cssDqStr), i + 1);
      case "'":
        return (c.to(state: _State.cssSqStr), i + 1);
    }
  }
  return (c, s.length);
}

final RegExp _cssUrl = RegExp(
  r'(?:^|[^A-Za-z0-9\-_\u0080-\ud7ff\ue000-\ufffd\ud800-\udfff])url[ \t\n\f\r]*$',
  caseSensitive: false,
);

bool _endsWithUrl(String s) => _cssUrl.hasMatch(s);

_Step _tCssStr(_Ctx c, String s) {
  final String ends = switch (c.state) {
    _State.cssDqStr || _State.cssDqUrl => '"',
    _State.cssSqStr || _State.cssSqUrl => "'",
    _ => '\t\n\f\r )',
  };
  int k = 0;
  for (int i = 0; i < s.length; i++) {
    if (s[i] == r'\') {
      if (++i == s.length) return _partialEscape('CSS', s);
      c = _tUrl(c, _decodeCss(s.substring(0, i + 1))).$1;
      k = i + 1;
    } else if (ends.contains(s[i])) {
      return (c.to(state: _State.css), i + 1);
    }
  }
  return (_tUrl(c, _decodeCss(s.substring(k))).$1, s.length);
}

// ---------------------------------------------------------------------------
// JavaScript
// ---------------------------------------------------------------------------

final RegExp _jsTrailingSpace = RegExp(
  '[\f\n\r\t\v \u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+\$',
);
final RegExp _jsLastWord = RegExp(r'[$0-9A-Z_a-z]*$');

/// Whether a slash after [text] starts a regexp or is a division.
_JsCtx _nextJsCtx(String text, _JsCtx preceding) {
  final String s = text.replaceFirst(_jsTrailingSpace, '');
  if (s == '') return preceding;
  final String c = s[s.length - 1];
  switch (c) {
    case '+' || '-':
      // ++ and -- are not regexp preceders, but + and - are
      int start = s.length - 1;
      while (start > 0 && s[start - 1] == c) {
        start--;
      }
      return (s.length - start).isOdd ? _JsCtx.regexp : _JsCtx.divOp;
    case '.':
      // handle "42."
      return s.length != 1 && '0123456789'.contains(s[s.length - 2])
          ? _JsCtx.divOp
          : _JsCtx.regexp;
    case ',' || '<' || '>' || '=' || '*' || '%' || '&' || '|' || '^' || '?':
      return _JsCtx.regexp;
    case '!' || '~' || '(' || '[' || ':' || ';' || '{' || '}':
      return _JsCtx.regexp;
  }
  final String word = _jsLastWord.firstMatch(s)![0]!;
  return _regexpPreceders.contains(word) ? _JsCtx.regexp : _JsCtx.divOp;
}

const Set<String> _regexpPreceders = <String>{
  'break', 'case', 'continue', 'delete', 'do', 'else', 'finally', 'in', //
  'instanceof', 'return', 'throw', 'try', 'typeof', 'void',
};

const Set<String> _jsTypes = <String>{
  '', 'application/ecmascript', 'application/javascript', 'application/json', //
  'application/ld+json', 'application/x-ecmascript', //
  'application/x-javascript', 'module', 'text/ecmascript', //
  'text/javascript', 'text/javascript1.0', 'text/javascript1.1', //
  'text/javascript1.2', 'text/javascript1.3', 'text/javascript1.4', //
  'text/javascript1.5', 'text/jscript', 'text/livescript', //
  'text/x-ecmascript', 'text/x-javascript',
};

bool _isJsType(String mime) =>
    _jsTypes.contains(mime.split(';').first.toLowerCase().trim());

String _jsValEscaper(List<Object?> args) {
  final Object? value = args.length == 1 ? args.first : sprint(args);
  String json;
  try {
    json = jsonEncode(
      value is HTML ? value.value : _sorted(value),
      toEncodable: (Object? o) {
        try {
          return (o as dynamic).toJson();
        } on NoSuchMethodError {
          return o.toString();
        }
      },
    );
  } catch (e) {
    final String text = '$e'
        .replaceAllMapped(
          RegExp('<(/?)script', caseSensitive: false),
          (Match m) => '\\x3C${m[1]}script',
        )
        .replaceAll('*/', '* /')
        .replaceAll('<!--', r'\x3C!--');
    return ' /* $text */null ';
  }
  // Go's JSON has no HTML characters
  json = json.replaceAllMapped(
    RegExp('[<>&\u2028\u2029]'),
    (Match m) =>
        '\\u${m[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
  );
  // a space around names and numbers, so they do not join with their neighbours
  final bool pad =
      _jsIdentPart.hasMatch(json[0]) ||
      _jsIdentPart.hasMatch(json[json.length - 1]);
  return pad ? ' $json ' : json;
}

final RegExp _jsIdentPart = RegExp(r'^[$0-9A-Z_a-z]$');

/// Go writes map keys sorted.
Object? _sorted(Object? v) {
  if (v is Map<Object?, Object?>) {
    return <String, Object?>{
      for (final Object? k
          in v.keys.toList()
            ..sort((Object? a, Object? b) => '$a'.compareTo('$b')))
        '$k': _sorted(v[k]),
    };
  }
  return v is List<Object?> ? v.map(_sorted).toList() : v;
}

String _replace(String s, RegExp find, String Function(String c) to) =>
    s.contains(find) ? s.replaceAllMapped(find, (Match m) => to(m[0]!)) : s;

String _jsEscape(String c) => switch (c) {
  '\t' => r'\t',
  '\n' => r'\n',
  '\f' => r'\f',
  '\r' => r'\r',
  '/' => r'\/',
  r'\' => r'\\',
  _ => '\\u${c.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
};

final RegExp _jsStr = RegExp('[\x00-\x1f"`&\'+/<>\\\\\u2028\u2029]');
final RegExp _jsTmpl = RegExp('[\x00-\x1f"`&\'+/<>\\\\\${}\u2028\u2029]');
final RegExp _jsRegexp = RegExp(
  '[\x00-\x1f"\$&\'()*+\\-./<>?[\\\\\\]^{|}\u2028\u2029]',
);

/// Go's `template.JSEscapeString`, the `js` function.
String goJsEscape(String s) => _replace(
  s,
  RegExp('[\x00-\x1f\\\\\'"<>&=\u2028\u2029]'),
  (String c) => switch (c) {
    r'\' => r'\\',
    "'" => r"\'",
    '"' => r'\"',
    _ =>
      '\\u${c.codeUnitAt(0).toRadixString(16).toUpperCase().padLeft(4, '0')}',
  },
);

// ---------------------------------------------------------------------------
// CSS
// ---------------------------------------------------------------------------

final RegExp _cssEscape = RegExp(
  r'\\(?:([0-9a-fA-F]{1,6})(?:\r\n|[\t\n\f\r ])?|([\s\S]))',
);

String _decodeCss(String s) => !s.contains(r'\')
    ? s
    : s.replaceAllMapped(_cssEscape, (Match m) {
        final String? hex = m[1];
        if (hex == null) return m[2]!;
        final int rune = int.parse(hex, radix: 16);
        if (rune <= 0x10ffff) return String.fromCharCode(rune);
        return String.fromCharCode(rune >> 4) + hex[hex.length - 1];
      });

final RegExp _cssSpecial = RegExp('[\x00\t\n\f\r"&\'()+/:;<>\\\\{}]');

String _cssEscaper(List<Object?> args) {
  final String s = _stringify(args);
  return s.replaceAllMapped(_cssSpecial, (Match m) {
    final String c = m[0]!;
    if (c == r'\') return r'\\';
    final String hex = c.codeUnitAt(0).toRadixString(16);
    // a space ends the escape when the next character could be part of it
    final bool space =
        m.end == s.length || RegExp('[0-9a-fA-F\t\n\f\r ]').hasMatch(s[m.end]);
    return space ? '\\$hex ' : '\\$hex';
  });
}

/// Allows innocuous CSS values: quantities, ids, classes, colors, keywords.
String _cssValueFilter(List<Object?> args) {
  final String s = _decodeCss(_stringify(args));
  if (s.contains(RegExp('[\x00"\'()/;@[\\\\\\]`{}<>]|--'))) {
    return _filterFailsafe;
  }
  final String id = s.replaceAll(RegExp('[^A-Za-z0-9_-]'), '').toLowerCase();
  return id.contains('expression') || id.contains('mozbinding')
      ? _filterFailsafe
      : s;
}

// ---------------------------------------------------------------------------
// URL
// ---------------------------------------------------------------------------

String _urlFilter(List<Object?> args) {
  final String s = _stringify(args);
  return _isSafeUrl(s) ? s : '#$_filterFailsafe';
}

/// No scheme, or http, https or mailto.
bool _isSafeUrl(String s) {
  final int i = s.indexOf(':');
  if (i < 0) return true;
  final String protocol = s.substring(0, i);
  return protocol.contains('/') ||
      const <String>{'http', 'https', 'mailto'}.contains(protocol.toLowerCase());
}

final Set<int> _urlPlain = '-._~'.codeUnits.toSet();
final Set<int> _urlReserved = r'!#$&*+,/:;=?@[]'.codeUnits.toSet();

bool _isAlnum(int c) =>
    c >= 48 && c <= 57 || c >= 65 && c <= 90 || c >= 97 && c <= 122;

bool _isHexDigit(int c) =>
    c >= 48 && c <= 57 || c >= 65 && c <= 70 || c >= 97 && c <= 102;

/// Escapes a part of a URL. With [normalize] only the characters that can not
/// be in a URL are escaped.
String _urlProcess(String s, bool normalize) {
  final List<int> b = utf8.encode(s);
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < b.length; i++) {
    final int c = b[i];
    if (_isAlnum(c) ||
        _urlPlain.contains(c) ||
        normalize &&
            (_urlReserved.contains(c) ||
                c == 0x25 &&
                    i + 2 < b.length &&
                    _isHexDigit(b[i + 1]) &&
                    _isHexDigit(b[i + 2]))) {
      out.writeCharCode(c);
    } else {
      out.write('%${c.toRadixString(16).padLeft(2, '0')}');
    }
  }
  return out.toString();
}

String _srcsetEscaper(List<Object?> args) =>
    _stringify(args).split(',').map(_srcsetElement).join(',');

final RegExp _srcset = RegExp(
  r'^([\t\n\f\r ]*)([^\t\n\f\r ]*)([\t\n\f\r A-Za-z0-9]*)$',
);

String _srcsetElement(String s) {
  final RegExpMatch? m = _srcset.firstMatch(s);
  if (m == null || !_isSafeUrl(m[2]!)) return '#$_filterFailsafe';
  return '${m[1]}${_urlProcess(m[2]!, true)}${m[3]}';
}

/// Go's `url.QueryEscape`, the `urlquery` function.
String goQueryEscape(String s) {
  final StringBuffer out = StringBuffer();
  for (final int c in utf8.encode(s)) {
    if (_isAlnum(c) || _urlPlain.contains(c)) {
      out.writeCharCode(c);
    } else if (c == 0x20) {
      out.write('+');
    } else {
      out.write('%${c.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// HTML
// ---------------------------------------------------------------------------

/// What an unsafe value is replaced with.
const String _filterFailsafe = 'ZgotmplZ';

String _stringify(List<Object?> args) {
  if (args.length == 1) {
    final Object? a = args.first;
    if (a is String) return a;
    if (a == null) return '';
  }
  return sprint(args.nonNulls.toList());
}

bool _isHtml(List<Object?> args) => args.length == 1 && args.first is HTML;

final RegExp _htmlSpecial = RegExp('[\x00"&\'+<>]');
final RegExp _htmlNormSpecial = RegExp('[\x00"\'+<>]');
final RegExp _nospaceSpecial = RegExp('[\x00\t-\r "&\'+<=>`\ufdd0-\ufdef\ufff0-\uffff]');
final RegExp _nospaceNormSpecial = RegExp('[\x00\t-\r "\'+<=>`\ufdd0-\ufdef\ufff0-\uffff]');

String _htmlChar(String c) => switch (c) {
  '\x00' => '\ufffd',
  '&' => '&amp;',
  '<' => '&lt;',
  '>' => '&gt;',
  _ => '&#${c.codeUnitAt(0)};',
};

String _nospaceChar(String c) {
  final int u = c.codeUnitAt(0);
  if (u == 0) return '&#xfffd;';
  return u > 0xff ? '&#x${u.toRadixString(16)};' : _htmlChar(c);
}

/// Go's `template.HTMLEscapeString`, the `html` function.
String goHtmlEscape(String s) =>
    _replace(s, RegExp('[\x00"&\'<>]'), _htmlChar);

String _htmlEscaper(List<Object?> args) => _isHtml(args)
    ? (args.first! as HTML).value
    : _replace(_stringify(args), _htmlSpecial, _htmlChar);

String _attrEscaper(List<Object?> args) => _isHtml(args)
    ? _replace(_stripTags(_stringify(args)), _htmlNormSpecial, _htmlChar)
    : _replace(_stringify(args), _htmlSpecial, _htmlChar);

String _rcdataEscaper(List<Object?> args) => _replace(
  _stringify(args),
  _isHtml(args) ? _htmlNormSpecial : _htmlSpecial,
  _htmlChar,
);

String _nospaceEscaper(List<Object?> args) {
  final String s = _stringify(args);
  if (s == '') return _filterFailsafe;
  return _isHtml(args)
      ? _replace(_stripTags(s), _nospaceNormSpecial, _nospaceChar)
      : _replace(s, _nospaceSpecial, _nospaceChar);
}

/// Accepts valid parts of an HTML attribute or tag name.
String _htmlNameFilter(List<Object?> args) {
  final String s = _stringify(args).toLowerCase();
  // a name that needs special escaping rules is not allowed, because the
  // context of its value is not known
  if (s == '' ||
      _attrType(s) != _Type.plain ||
      !RegExp(r'^[a-z0-9]+$').hasMatch(s)) {
    return _filterFailsafe;
  }
  return s;
}

/// Takes a snippet of HTML and returns only the text content.
String _stripTags(String html) {
  final StringBuffer b = StringBuffer();
  _Ctx c = const _Ctx(_State.text);
  int i = 0;
  bool allText = true;
  while (i != html.length) {
    if (c.delim == _Delim.none) {
      final bool raw =
          c.element != _Element.none && !_inTag.contains(c.state);
      final String rest = html.substring(i);
      final (_Ctx d, int read) = raw
          ? _tSpecialTagEnd(c, rest)
          : _transition(c, rest);
      final int i1 = i + read;
      if (c.state == _State.text || c.state == _State.rcdata) {
        int j = i1;
        if (d.state != c.state) {
          final int lt = j == 0 ? -1 : html.lastIndexOf('<', j - 1);
          if (lt >= i) j = lt;
        }
        b.write(html.substring(i, j));
      } else {
        allText = false;
      }
      c = d;
      i = i1;
      continue;
    }
    final int end = _delimEnd(c.delim, html.substring(i));
    if (end < 0) break;
    i += end + (c.delim == _Delim.spaceOrTagEnd ? 0 : 1);
    c = _Ctx(_State.tag, element: c.element);
  }
  if (allText) return html;
  if (c.state == _State.text || c.state == _State.rcdata) {
    b.write(html.substring(i));
  }
  return b.toString();
}

/// The escapers that [Escaper] adds to the pipelines.
final Map<String, String Function(List<Object?>)> escapers =
    <String, String Function(List<Object?>)>{
      '_attrescaper': _attrEscaper,
      '_commentescaper': (List<Object?> args) => '',
      '_cssescaper': _cssEscaper,
      '_cssvaluefilter': _cssValueFilter,
      '_htmlnamefilter': _htmlNameFilter,
      '_htmlescaper': _htmlEscaper,
      '_jsregexpescaper': (List<Object?> args) {
        final String s = _stringify(args);
        if (s == '') return '(?:)';
        return _replace(
          s,
          _jsRegexp,
          (String c) =>
              r'$()*-.?[]^{|}'.contains(c) ? '\\$c' : _jsEscape(c),
        );
      },
      '_jsstrescaper': (List<Object?> args) =>
          _replace(_stringify(args), _jsStr, _jsEscape),
      '_jstmpllitescaper': (List<Object?> args) =>
          _replace(_stringify(args), _jsTmpl, _jsEscape),
      '_jsvalescaper': _jsValEscaper,
      '_nospaceescaper': _nospaceEscaper,
      '_rcdataescaper': _rcdataEscaper,
      '_srcsetescaper': _srcsetEscaper,
      '_urlescaper': (List<Object?> args) =>
          _urlProcess(_stringify(args), false),
      '_urlfilter': _urlFilter,
      '_urlnormalizer': (List<Object?> args) =>
          _urlProcess(_stringify(args), true),
      '_eval_args_': _stringify,
    };

enum _Type { plain, css, html, js, url, srcset, unsafe }

const Map<_Type, Set<String>> _attrTypes = <_Type, Set<String>>{
  _Type.url: <String>{
    'action', 'archive', 'background', 'cite', 'classid', 'codebase', 'data', //
    'formaction', 'href', 'icon', 'longdesc', 'manifest', 'poster', //
    'profile', 'src', 'usemap', 'xmlns',
  },
  _Type.unsafe: <String>{
    'accept-charset', 'async', 'challenge', 'charset', 'content', //
    'crossorigin', 'defer', 'enctype', 'form', 'formenctype', 'formmethod', //
    'formnovalidate', 'http-equiv', 'keytype', 'language', 'method', //
    'novalidate', 'pattern', 'rel', 'sandbox', 'type', 'value',
  },
  _Type.css: <String>{'style'},
  _Type.html: <String>{'srcdoc'},
  _Type.srcset: <String>{'srcset'},
  // known plain names that the rules at the end of _attrType would change
  _Type.plain: <String>{'srclang'},
};

_Type _attrType(String name) {
  if (name.startsWith('data-')) {
    // strip data- so that custom attribute heuristics below are widely applied
    name = name.substring(5);
  } else {
    final int colon = name.indexOf(':');
    if (colon >= 0) {
      if (name.substring(0, colon) == 'xmlns') return _Type.url;
      name = name.substring(colon + 1);
    }
  }
  for (final MapEntry<_Type, Set<String>> e in _attrTypes.entries) {
    if (e.value.contains(name)) return e.key;
  }
  // treat partial event handler names as script
  if (name.startsWith('on')) return _Type.js;
  // heuristics to prevent "javascript:..." injection in custom data
  // attributes and custom attributes like g:tweetUrl
  if (name.contains('src') || name.contains('uri') || name.contains('url')) {
    return _Type.url;
  }
  return _Type.plain;
}
