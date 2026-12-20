// No upstream file: Go's text/template execution, for the template package.
// Copyright 2011 The Go Authors. BSD licence.
import 'dart:convert';

import 'package:dox_annotation/dox_annotation.dart' show JsonReadable;

import '../cast.dart' show byteLength, formatFloat, formatValue;
import 'escape.dart';
import 'parse.dart';

/// Marks a text that is already safe HTML (Go's `template.HTML`), so it is not
/// escaped.
class HTML {
  const HTML(this.value);
  final String value;

  @override
  String toString() => value;
}

/// An object whose methods can be called in a template, like
/// `{{.record.GetString "title"}}`. (Go finds them with reflection.)
///
/// The fields of other objects come from [JsonReadable] or `toJson()`.
abstract interface class TemplateObject {
  /// The result of a method or field, or [missing] when there is none.
  Object? templateCall(String name, List<Object?> args, Object? missing);
}

/// A value that does not exist, like a missing map key.
class _Missing {
  const _Missing();

  @override
  String toString() => '<no value>';
}

const _Missing _missing = _Missing();

class _Break implements Exception {
  const _Break();
}

class _Continue implements Exception {
  const _Continue();
}

const int _maxExecDepth = 100000 ~/ 100; // the Dart stack is smaller than Go's

/// Runs the template [name] of [set] with [data] as the dot.
String execute(
  Map<String, List<Node>> set,
  Map<String, Function> funcs,
  String name,
  Object? data,
) {
  final StringBuffer out = StringBuffer();
  _State(set, funcs, name, out, 0, data).walk(data, set[name]!);
  return out.toString();
}

class _State {
  _State(this.set, this.funcs, this.name, this.out, this.depth, Object? dot)
    : vars = <(String, Object?)>[(r'$', dot)];

  final Map<String, List<Node>> set;
  final Map<String, Function> funcs;
  final String name;
  final StringBuffer out;
  final int depth;
  final List<(String, Object?)> vars;
  int line = 0;

  Never _fail(String message) => throw TemplateException(
    'template: $name:$line: executing "$name": $message',
  );

  void walk(Object? dot, List<Node> nodes) {
    for (final Node n in nodes) {
      switch (n) {
        case TextNode():
          out.write(n.text);
        case ActionNode():
          line = n.line;
          final Object? v = _pipeline(dot, n.pipe);
          if (n.pipe.decl.isEmpty) {
            out.write(v == null ? '<no value>' : formatValue(v));
          }
        case BranchNode():
          line = n.line;
          final int mark = vars.length;
          if (n.kind == BranchKind.range) {
            _range(dot, n);
          } else {
            final Object? v = _pipeline(dot, n.pipe);
            if (_truth(v)) {
              walk(n.kind == BranchKind.withKind ? v : dot, n.list);
            } else if (n.elseList != null) {
              walk(dot, n.elseList!);
            }
          }
          vars.length = mark;
        case TemplateNode():
          line = n.line;
          final List<Node>? body = set[n.name];
          if (body == null) _fail('template "${n.name}" not defined');
          if (depth >= _maxExecDepth) {
            _fail('exceeded maximum template depth ($_maxExecDepth)');
          }
          final Object? arg = n.pipe == null ? null : _pipeline(dot, n.pipe!);
          _State(set, funcs, n.name, out, depth + 1, arg).walk(arg, body);
        case JumpNode():
          throw n.isBreak ? const _Break() : const _Continue();
      }
    }
  }

  void _range(Object? dot, BranchNode n) {
    final Object? v = _pipeline(dot, n.pipe);
    final List<String> decl = n.pipe.decl;
    final int mark = vars.length;

    bool each(Object? index, Object? item) {
      if (decl.isNotEmpty) {
        if (n.pipe.isAssign) {
          if (decl.length > 1) {
            _setVar(decl[0], index);
            _setVar(decl[1], item);
          } else {
            _setVar(decl[0], item);
          }
        } else if (decl.length > 1) {
          vars[mark - 2] = (decl[0], index);
          vars[mark - 1] = (decl[1], item);
        } else {
          vars[mark - 1] = (decl[0], item);
        }
      }
      try {
        walk(item, n.list);
      } on _Continue {
        // the next item
      } on _Break {
        return false;
      } finally {
        vars.length = mark;
      }
      return true;
    }

    bool ran = false;
    switch (v) {
      case null || _Missing():
        break; // it acts like an empty map
      case int():
        if (decl.length > 1) {
          _fail("can't use $v to iterate over more than one variable");
        }
        for (int i = 0; i < v; i++) {
          ran = true;
          if (!each(null, i)) return;
        }
      case Map<Object?, Object?>():
        final List<Object?> keys = v.keys.toList()
          ..sort(
            (Object? a, Object? b) =>
                a is num && b is num ? a.compareTo(b) : '$a'.compareTo('$b'),
          );
        for (final Object? k in keys) {
          ran = true;
          if (!each(k, v[k])) return;
        }
      case Iterable<Object?>():
        int i = 0;
        for (final Object? item in v) {
          ran = true;
          if (!each(i++, item)) return;
        }
      default:
        _fail("range can't iterate over ${formatValue(v)}");
    }
    if (!ran && n.elseList != null) walk(dot, n.elseList!);
  }

  void _setVar(String name, Object? value) {
    for (int i = vars.length - 1; i >= 0; i--) {
      if (vars[i].$1 == name) {
        vars[i] = (name, value);
        return;
      }
    }
    _fail('undefined variable: $name');
  }

  // ---- values ----

  Object? _pipeline(Object? dot, Pipe pipe) {
    Object? value = _noFinal;
    for (final List<Expr> cmd in pipe.cmds) {
      value = _command(dot, cmd, value);
    }
    for (final String name in pipe.decl) {
      if (pipe.isAssign) {
        _setVar(name, value);
      } else {
        vars.add((name, value));
      }
    }
    return identical(value, _missing) ? (pipe.decl.isEmpty ? _missing : value) : value;
  }

  /// There is no value from a previous command.
  static const Object _noFinal = Object();

  Object? _command(Object? dot, List<Expr> cmd, Object? last) {
    final Expr first = cmd.first;
    final bool hasArgs = cmd.length > 1 || !identical(last, _noFinal);
    switch (first) {
      case IdentExpr():
        return _function(dot, first.name, cmd, last);
      case FieldExpr():
        return _fields(dot, first, hasArgs ? _args(dot, cmd, last) : null);
      default:
        if (hasArgs) _fail("can't give argument to non-function $first");
        if (first is ValueExpr && first.value == null) {
          _fail('nil is not a command');
        }
        return _value(dot, first);
    }
  }

  List<Object?> _args(Object? dot, List<Expr> cmd, Object? last) => <Object?>[
    for (int i = 1; i < cmd.length; i++) _plain(_value(dot, cmd[i])),
    if (!identical(last, _noFinal)) _plain(last),
  ];

  static Object? _plain(Object? v) => identical(v, _missing) ? null : v;

  Object? _value(Object? dot, Expr e) => switch (e) {
    DotExpr() => dot,
    ValueExpr() => e.value,
    VariableExpr() => _var(e.name),
    FieldExpr() => _fields(dot, e, null),
    IdentExpr() => _function(dot, e.name, <Expr>[e], _noFinal),
    PipeExpr() => _pipeline(dot, e.pipe),
  };

  Object? _var(String name) {
    for (int i = vars.length - 1; i >= 0; i--) {
      if (vars[i].$1 == name) return vars[i].$2;
    }
    _fail('undefined variable: $name');
  }

  Object? _fields(Object? dot, FieldExpr e, List<Object?>? args) {
    final Expr? target = e.target;
    Object? v = target == null ? dot : _value(dot, target);
    for (int i = 0; i < e.names.length; i++) {
      v = _field(v, e.names[i], i == e.names.length - 1 ? args : null);
    }
    return v;
  }

  Object? _field(Object? target, String name, List<Object?>? args) {
    if (identical(target, _missing)) return _missing;
    if (target == null) _fail('nil pointer evaluating interface {}.$name');
    Object? value;
    if (target is Map<Object?, Object?>) {
      value = target[name];
      if (value == null && !target.containsKey(name)) value = _missing;
    } else {
      if (target is TemplateObject) {
        try {
          value = target.templateCall(name, args ?? const <Object?>[], _missing);
        } on TemplateException {
          rethrow;
        } catch (e) {
          _fail('error calling $name: $e');
        }
        if (!identical(value, _missing)) return value;
      }
      value = target is JsonReadable
          ? target.readJson(name, _missing)
          : _missing;
      if (identical(value, _missing)) value = _jsonField(target, name);
      if (identical(value, _missing)) {
        _fail("can't evaluate field $name in type ${target.runtimeType}");
      }
    }
    if (args != null) _fail('$name is not a method but has arguments');
    return value;
  }

  static Object? _jsonField(Object target, String name) {
    if (target is String || target is num || target is bool || target is List) {
      return _missing;
    }
    try {
      final Object? json = (target as dynamic).toJson();
      if (json is Map<Object?, Object?> && json.containsKey(name)) {
        return json[name];
      }
    } on NoSuchMethodError {
      // no fields
    }
    return _missing;
  }

  Object? _function(Object? dot, String name, List<Expr> cmd, Object? last) {
    final bool custom = funcs.containsKey(name);
    if (!custom && (name == 'and' || name == 'or')) {
      // these two do not evaluate more arguments than needed
      Object? v;
      for (int i = 1; i < cmd.length; i++) {
        v = _value(dot, cmd[i]);
        if (_truth(v) == (name == 'or')) return v;
      }
      if (!identical(last, _noFinal)) return last;
      if (cmd.length == 1) {
        _fail('wrong number of args for $name: want at least 1 got 0');
      }
      return v;
    }
    final List<Object?> args = _args(dot, cmd, last);
    final String Function(List<Object?>)? escaper = escapers[name];
    if (escaper != null) return escaper(args);
    try {
      if (custom) return Function.apply(funcs[name]!, args);
      return _builtin(name, args);
    } on TemplateException {
      rethrow;
    } on NoSuchMethodError {
      _fail('wrong number of args for $name: got ${args.length}');
    } catch (e) {
      _fail('error calling $name: $e');
    }
  }
}

/// The functions that every template has.
const Set<String> builtins = <String>{
  'and', 'call', 'html', 'index', 'slice', 'js', 'len', 'not', 'or', 'print', //
  'printf', 'println', 'urlquery', 'eq', 'ge', 'gt', 'le', 'lt', 'ne',
};

bool _truth(Object? v) => switch (v) {
  null || _Missing() => false,
  bool() => v,
  num() => v != 0,
  String() => v.isNotEmpty,
  HTML() => v.value.isNotEmpty,
  Map<Object?, Object?>() => v.isNotEmpty,
  Iterable<Object?>() => v.isNotEmpty,
  _ => true,
};

Object? _builtin(String name, List<Object?> args) {
  void count(int min, [int? max]) {
    if (args.length < min || max != null && args.length > max) {
      throw TemplateException(
        'wrong number of args for $name: want ${max == min ? '' : 'at least '}$min got ${args.length}',
      );
    }
  }

  switch (name) {
    case 'call':
      count(1);
      final Object? fn = args.first;
      if (fn == null) throw 'call of nil';
      if (fn is! Function) throw 'non-function of type ${fn.runtimeType}';
      return Function.apply(fn, args.sublist(1));
    case 'html':
      return goHtmlEscape(sprint(args));
    case 'js':
      return goJsEscape(sprint(args));
    case 'urlquery':
      return goQueryEscape(sprint(args));
    case 'index':
      count(1);
      return _index(args);
    case 'slice':
      count(1);
      return _slice(args);
    case 'len':
      count(1, 1);
      return switch (args.first) {
        final String s => byteLength(s),
        final HTML s => byteLength(s.value),
        final Map<Object?, Object?> m => m.length,
        final Iterable<Object?> l => l.length,
        null => throw 'len of nil pointer',
        final Object v => throw 'len of type ${v.runtimeType}',
      };
    case 'not':
      count(1, 1);
      return !_truth(args.first);
    case 'print':
      return sprint(args);
    case 'println':
      return '${args.map(formatValue).join(' ')}\n';
    case 'printf':
      count(1);
      return _printf(formatValue(args.first), args.sublist(1));
    case 'eq':
      if (args.length < 2) throw 'missing argument for comparison';
      return args.skip(1).any((Object? b) => _equal(args.first, b));
    case 'ne':
      count(2, 2);
      return !_equal(args[0], args[1]);
    case 'lt':
      count(2, 2);
      return _compare(args[0], args[1]) < 0;
    case 'le':
      count(2, 2);
      return _compare(args[0], args[1]) <= 0;
    case 'gt':
      count(2, 2);
      return _compare(args[0], args[1]) > 0;
    case 'ge':
      count(2, 2);
      return _compare(args[0], args[1]) >= 0;
  }
  throw 'unknown function $name';
}

bool _equal(Object? a, Object? b) {
  if (a == null || b == null) return a == null && b == null;
  // Go refuses to compare an int with a float, but a number of a JS hook has
  // only one type, so numbers are compared by value.
  final bool basicA = a is num || a is String || a is bool;
  final bool basicB = b is num || b is String || b is bool;
  if (basicA != basicB ||
      basicA && (a is num != b is num || a is String != b is String)) {
    throw 'incompatible types for comparison: ${a.runtimeType} and ${b.runtimeType}';
  }
  if (a is Map || a is List || b is Map || b is List) {
    throw 'non-comparable type ${formatValue(a)}: ${a.runtimeType}';
  }
  return a == b;
}

int _compare(Object? a, Object? b) {
  if (a is num && b is num) return a.compareTo(b);
  if (a is String && b is String) return a.compareTo(b);
  final bool basic =
      (a is num || a is String) && (b is num || b is String);
  throw basic
      ? 'incompatible types for comparison'
      : 'invalid type for comparison';
}

int _indexArg(Object? index, int max) {
  if (index is! int) {
    throw index == null
        ? 'cannot index slice/array with nil'
        : 'cannot index slice/array with type ${index.runtimeType}';
  }
  if (index < 0 || index > max) throw 'index out of range: $index';
  return index;
}

Object? _index(List<Object?> args) {
  Object? item = args.first;
  if (item == null) throw 'index of untyped nil';
  for (final Object? index in args.skip(1)) {
    switch (item) {
      case null:
        throw 'index of nil pointer';
      case Map<Object?, Object?>():
        item = item[index];
      case List<Object?>():
        final int i = _indexArg(index, item.length);
        if (i == item.length) throw 'index out of range: $i';
        item = item[i];
      case String():
        final List<int> bytes = utf8.encode(item);
        final int i = _indexArg(index, bytes.length);
        if (i == bytes.length) throw 'index out of range: $i';
        item = bytes[i];
      default:
        throw "can't index item of type ${item.runtimeType}";
    }
  }
  return item;
}

Object? _slice(List<Object?> args) {
  final Object? item = args.first;
  if (item == null) throw 'slice of untyped nil';
  if (args.length > 4) throw 'too many slice indexes: ${args.length - 1}';
  if (item is! String && item is! List<Object?>) {
    throw "can't slice item of type ${item.runtimeType}";
  }
  if (item is String && args.length == 4) throw 'cannot 3-index slice a string';
  final List<Object?> list = item is String
      ? utf8.encode(item)
      : item as List<Object?>;
  final int from = args.length > 1 ? _indexArg(args[1], list.length) : 0;
  final int to = args.length > 2
      ? _indexArg(args[2], list.length)
      : list.length;
  if (from > to) throw 'invalid slice index: $from > $to';
  final List<Object?> part = list.sublist(from, to);
  return item is String
      ? utf8.decode(part.cast<int>(), allowMalformed: true)
      : part;
}

/// Go's `fmt.Sprint`: a space between two values when none of them is a text.
String sprint(List<Object?> args) {
  if (args.length == 1) return formatValue(args.first);
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < args.length; i++) {
    if (i > 0 && args[i] is! String && args[i - 1] is! String) out.write(' ');
    out.write(formatValue(args[i]));
  }
  return out.toString();
}

final RegExp _verb = RegExp(
  r'%([-+# 0]*)(\d+|\*)?(?:\.(\d+|\*)?)?([a-zA-Z%])|%',
);

/// The verbs of Go's `fmt.Sprintf` for the values that a template can have.
String _printf(String format, List<Object?> args) {
  int next = 0;
  final String out = format.replaceAllMapped(_verb, (Match m) {
    final String? verb = m[4];
    if (verb == null) return '%!(NOVERB)';
    if (verb == '%') return '%';
    Object? take() => args[next++];
    int? number(String? s) {
      if (s != '*') return s == null ? null : int.parse(s);
      final Object? v = next < args.length ? take() : null;
      return v is int ? v : null;
    }

    final String flags = m[1]!;
    int? width = number(m[2]);
    final bool hasPrecision = m[0]!.contains('.');
    final int? precision = number(m[3]) ?? (hasPrecision ? 0 : null);
    if (next >= args.length) return '%!$verb(MISSING)';
    final Object? v = take();
    bool left = flags.contains('-');
    if (width != null && width < 0) {
      left = true;
      width = -width;
    }
    String text = _format(verb, v, precision, flags);
    if (flags.contains('+') && v is num && v >= 0 && 'dfFeEgGv'.contains(verb)) {
      text = '+$text';
    } else if (flags.contains(' ') && v is num && v >= 0) {
      text = ' $text';
    }
    if (width == null) return text;
    if (left) return text.padRight(width);
    if (flags.contains('0') && v is num) {
      final bool sign = text.startsWith('-') || text.startsWith('+');
      return sign
          ? text[0] + text.substring(1).padLeft(width - 1, '0')
          : text.padLeft(width, '0');
    }
    return text.padLeft(width);
  });
  if (next >= args.length) return out;
  final String extra = args
      .skip(next)
      .map((Object? v) => '${_typeName(v)}=${formatValue(v)}')
      .join(', ');
  return '$out%!(EXTRA $extra)';
}

String _typeName(Object? v) => switch (v) {
  null => '<nil>',
  int() => 'int',
  double() => 'float64',
  bool() => 'bool',
  String() => 'string',
  _ => '${v.runtimeType}',
};

String _format(String verb, Object? v, int? precision, String flags) {
  String cut(String s) => precision == null || s.runes.length <= precision
      ? s
      : String.fromCharCodes(s.runes.take(precision));
  String exponent(String s) => s.replaceFirstMapped(
    RegExp(r'e([+-])(\d)$'),
    (Match m) => 'e${m[1]}0${m[2]}',
  );
  switch (verb) {
    case 'v':
      return v is String ? cut(v) : formatValue(v);
    case 's' when v is! num && v is! bool && v != null:
      return cut(formatValue(v));
    case 'q' when v is String:
      return jsonEncode(cut(v));
    case 'q' when v is int:
      return "'${String.fromCharCode(v)}'";
    case 't' when v is bool:
      return '$v';
    case 'T':
      return _typeName(v);
    case 'd' when v is int:
      return '$v';
    case 'b' when v is int:
      return v.toRadixString(2);
    case 'o' when v is int:
      return v.toRadixString(8);
    case 'c' when v is int:
      return String.fromCharCode(v);
    case 'U' when v is int:
      return 'U+${v.toRadixString(16).toUpperCase().padLeft(4, '0')}';
    case 'x' || 'X' when v is int || v is String:
      final String hex = v is int
          ? v.toRadixString(16)
          : utf8
                .encode(v! as String)
                .map((int b) => b.toRadixString(16).padLeft(2, '0'))
                .join();
      final String full = flags.contains('#') ? '0x$hex' : hex;
      return verb == 'X' ? full.toUpperCase() : full;
    case 'f' || 'F' when v is double:
      return v.isFinite ? v.toStringAsFixed(precision ?? 6) : formatFloat(v);
    case 'e' || 'E' when v is double:
      final String s = exponent(v.toStringAsExponential(precision ?? 6));
      return verb == 'E' ? s.toUpperCase() : s;
    case 'g' || 'G' when v is double:
      if (precision == null) return formatValue(v);
      final String s = v.toStringAsPrecision(precision == 0 ? 1 : precision);
      return s.contains('.') && !s.contains('e')
          ? s.replaceFirst(RegExp(r'\.?0+$'), '')
          : exponent(s);
  }
  return v == null
      ? '%!$verb(<nil>)'
      : '%!$verb(${_typeName(v)}=${formatValue(v)})';
}
