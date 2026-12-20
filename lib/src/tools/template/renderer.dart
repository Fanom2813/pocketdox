// Ported from: tools/template/renderer.go
import 'escape.dart';
import 'exec.dart';
import 'parse.dart';

/// The parsed templates of one [Renderer].
class ParsedTemplate {
  ParsedTemplate(this.name, this.funcs);

  /// The template that [Renderer.render] runs.
  final String name;
  final Map<String, Function> funcs;
  final Map<String, List<Node>> set = <String, List<Node>>{};

  TemplateException? _escapeError;
  bool _escaped = false;

  void parse(String name, String source) => TemplateParser(
    name,
    source,
    set,
    (String f) => builtins.contains(f) || funcs.containsKey(f),
  ).parse();

  String execute(Object? data) {
    if (!_escaped) {
      // like in Go, the escapers are added by the first execution
      _escaped = true;
      try {
        Escaper(set).escapeTemplate(name);
      } on TemplateException catch (e) {
        _escapeError = e;
      }
    }
    final TemplateException? error = _escapeError;
    if (error != null) throw error;
    return executeTemplate(data);
  }

  String executeTemplate(Object? data) => _run(set, funcs, name, data);
}

const String Function(
  Map<String, List<Node>>,
  Map<String, Function>,
  String,
  Object?,
)
_run = execute;

/// A single parsed template.
class Renderer {
  Renderer({this.template, this.parseError});

  final ParsedTemplate? template;
  final Object? parseError;

  /// Executes the template with the specified data as the dot object and
  /// returns the result as plain string.
  String render(Object? data) {
    final Object? error = parseError;
    if (error != null) throw error;
    final ParsedTemplate? t = template;
    if (t == null) throw const TemplateException('invalid or nil template');
    return t.execute(data);
  }
}
