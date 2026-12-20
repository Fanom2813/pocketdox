// Ported from: tools/template/renderer.go
import 'package:dox_view/dox_view.dart';

import 'translate.dart';

/// A single parsed template.
class Renderer {
  Renderer({this.template, this.name = '', this.parseError, this.globals = const <String, Object?>{}});

  final ViewEngine? template;

  /// The template of [template] that [render] runs.
  final String name;
  final Object? parseError;

  /// The values that every template can use, see `Registry.addGlobals`.
  final Map<String, Object?> globals;

  /// Executes the template with the specified data as the dot object and
  /// returns the result as plain string.
  String render(Object? data) {
    final Object? error = parseError;
    if (error != null) throw error;
    final ViewEngine? t = template;
    if (t == null) throw const TemplateException('invalid or nil template');
    return t.render(name, <String, Object?>{
      if (data is Map<Object?, Object?>)
        for (final MapEntry<Object?, Object?> e in data.entries) '${e.key}': e.value,
      '_': data,
    }, globals);
  }
}
