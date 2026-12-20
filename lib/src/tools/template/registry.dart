// Ported from: tools/template/registry.go
/// A thin wrapper around the views of Dox that implements a convenient registry to
/// load and cache templates on the fly. It also takes the usual syntax of Go's
/// `html/template`, see docs/templates.md.
///
/// ```dart
/// final Registry registry = Registry();
///
/// // the files set will be parsed only once and then cached
/// final Renderer page = await registry.loadFiles(<String>[
///   'layout.html',
///   'content.html',
/// ]);
/// final String html = page.render(<String, Object?>{'name': 'John'});
/// ```
library;

import 'dart:async';
import 'dart:io';

import 'package:dox_view/dox_view.dart';
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../lru_cache.dart';
import 'renderer.dart';
import 'translate.dart';

export 'package:dox_view/dox_view.dart' show SafeString;

export 'renderer.dart' show Renderer;
export 'translate.dart' show TemplateException;

/// A templates registry of one isolate.
///
/// Use the `load*` methods to load templates into the registry.
class Registry {
  Registry({this.embedded = const <String, String>{}, this.viewsDir = 'resources/views'});

  /// The folder of [view].
  final String viewsDir;

  /// Files that are part of the program, by their normalized path.
  final Map<String, String> embedded;

  /// The parsed templates. (Public for the tests.)
  ///
  /// The Go one has no limit. [loadString] has the text as key, so a text that is
  /// made for each request would fill the memory.
  final LruCache<String, Renderer> cache = LruCache<String, Renderer>(500);

  final Map<String, Function> _funcs = <String, Function>{};
  final Map<String, Object?> _globals = <String, Object?>{};

  /// The files of [viewsDir] by their name, like `posts/index`.
  Future<Map<String, String>>? _views;

  /// Registers new global template functions.
  ///
  /// The key of each map entry is the function name that will be used in the
  /// templates. If a function with the map entry name already exists it will be
  /// replaced with the new one.
  ///
  /// ```dart
  /// r.addFuncs(<String, Function>{
  ///   'toUpper': (String s) => s.toUpperCase(),
  /// });
  /// ```
  Registry addFuncs(Map<String, Function> funcs) {
    _funcs.addAll(funcs);
    return this;
  }

  /// Dart only: adds values that every template can use as `{{ name }}`, also the ones that are loaded already.
  ///
  /// The data of `render()` wins over a value with the same name.
  Registry addGlobals(Map<String, Object?> values) {
    for (final MapEntry<String, Object?> e in values.entries) {
      if (e.key.startsWith('_')) throw TemplateException('the name of a global can not start with _: ${e.key}');
      if (e.value is Function) throw TemplateException('${e.key} is a function, use addFuncs');
    }
    _globals.addAll(values);
    return this;
  }

  /// Dart only: the template [name] of [viewsDir], like `posts/index` for `posts/index.html` (or `.dox.html`).
  ///
  /// It finds the layouts, components and other templates that it uses by their name in the same folder.
  FutureOr<Renderer> view(String name) {
    final String key = 'view:$name';
    return cache.get(key) ??
        _cached(key, () async {
          final Map<String, String> files = await (_views ??= _readViews());
          if (!files.containsKey(name)) throw TemplateException('view "$name" not found in $viewsDir');
          return _renderer(_ViewLoader(files, _funcs.keys.toSet()), name);
        });
  }

  Future<Map<String, String>> _readViews() async {
    final String root = p.normalize(viewsDir);
    final Map<String, String> found = <String, String>{
      for (final MapEntry<String, String> e in embedded.entries)
        if (p.isWithin(root, e.key)) p.relative(e.key, from: root): e.value,
    };
    if (await Directory(root).exists()) {
      await for (final FileSystemEntity e in Directory(root).list(recursive: true)) {
        if (e is File && e.path.endsWith('.html')) found[p.relative(e.path, from: root)] = await e.readAsString();
      }
    }
    String name(String path) => p.split(path).join('/').replaceFirst(RegExp(r'\.html$'), '');
    final Map<String, String> views = <String, String>{
      for (final MapEntry<String, String> e in found.entries)
        if (e.key.endsWith('.html')) name(e.key): e.value,
    };
    // `a.dox.html` wins over `a.html`
    for (final String key in views.keys.where((String k) => k.endsWith('.dox')).toList()) {
      views[key.substring(0, key.length - 4)] = views.remove(key)!;
    }
    return views;
  }

  /// Caches (if not already) the specified filenames set as a single template
  /// and returns a ready to use [Renderer] instance.
  ///
  /// There must be at least 1 filename specified. The result is a plain value
  /// when the files are in the cache.
  FutureOr<Renderer> loadFiles(List<String> filenames) {
    final String key = filenames.join(',');
    return cache.get(key) ??
        _cached(key, () async {
          if (filenames.isEmpty) {
            throw const TemplateException(
              'html/template: no files named in call to ParseFiles',
            );
          }
          final List<String> sources = await Future.wait(
            filenames.map((String f) async => embedded[p.normalize(f)] ?? await File(f).readAsString()),
          );
          return _build(filenames, sources);
        });
  }

  /// Caches (if not already) the specified inline string as a single template
  /// and returns a ready to use [Renderer] instance.
  Renderer loadString(String text) {
    // the text is the key
    final Renderer? hit = cache.get(text);
    if (hit != null) return hit;
    Renderer found;
    try {
      found = _build(const <String>[''], <String>[text]);
    } catch (e) {
      found = Renderer(parseError: e);
    }
    cache.set(text, found);
    return found;
  }

  /// Caches (if not already) the specified directory and [globPatterns] pair as
  /// single template and returns a ready to use [Renderer] instance.
  ///
  /// There must be at least 1 file matching the provided patterns (note that
  /// most file names serves as glob patterns matching themselves).
  FutureOr<Renderer> loadFS(String dir, List<String> globPatterns) {
    final String key = '$dir$globPatterns';
    return cache.get(key) ??
        _cached(key, () async {
          final List<String> files = <String>[];
          for (final String pattern in globPatterns) {
            final List<String> found = await _glob(dir, pattern);
            if (found.isEmpty) {
              throw TemplateException(
                'template: pattern matches no files: "$pattern"',
              );
            }
            files.addAll(found);
          }
          if (files.isEmpty) {
            throw const TemplateException(
              'html/template: no files named in call to ParseFiles',
            );
          }
          return _build(
            files,
            await Future.wait(files.map((String f) => File(f).readAsString())),
          );
        });
  }

  Future<Renderer> _cached(
    String key,
    Future<Renderer> Function() load,
  ) async {
    Renderer found;
    try {
      found = await load();
    } catch (e) {
      found = Renderer(parseError: e);
    }
    cache.set(key, found);
    return found;
  }

  Renderer _build(List<String> files, List<String> sources) {
    final Map<String, String> templates = <String, String>{};
    for (int i = 0; i < files.length; i++) {
      translateTemplate(p.basename(files[i]), sources[i], templates, _funcs.keys.toSet());
    }
    final Renderer found = _renderer(MemoryTemplateLoader(templates), p.basename(files.first));
    // finds the syntax errors
    templates.keys.forEach(found.template!.template);
    return found;
  }

  Renderer _renderer(TemplateLoader loader, String name) {
    final ViewEngine engine = ViewEngine(
      loader,
      bladeWarnings: false,
      globals: <String, Object?>{..._funcs, '_f': Map<String, Function>.of(_funcs), '_c': templateHelpers},
    );
    engine.template(name);
    return Renderer(template: engine, name: name, globals: _globals);
  }

  /// Go's `fs.Glob`: each part of the pattern matches one path segment.
  static Future<List<String>> _glob(String root, String pattern) async {
    List<String> dirs = <String>[root];
    for (final String part in pattern.split('/')) {
      final List<String> next = <String>[];
      final bool plain = !part.contains(RegExp(r'[*?\[\\]'));
      for (final String dir in dirs) {
        if (plain) {
          final String path = p.join(dir, part);
          if (await FileSystemEntity.type(path) !=
              FileSystemEntityType.notFound) {
            next.add(path);
          }
        } else if (await FileSystemEntity.isDirectory(dir)) {
          final RegExp re = _globRegex(part);
          next.addAll(<String>[
            await for (final FileSystemEntity e in Directory(dir).list())
              if (re.hasMatch(p.basename(e.path))) e.path,
          ]..sort());
        }
      }
      dirs = next;
    }
    return dirs;
  }

  static RegExp _globRegex(String part) {
    final StringBuffer re = StringBuffer('^');
    for (int i = 0; i < part.length; i++) {
      final String c = part[i];
      switch (c) {
        case '*':
          re.write('[^/]*');
        case '?':
          re.write('[^/]');
        case '[':
          final int end = part.indexOf(']', i + 2);
          if (end < 0) throw const MessageException('syntax error in pattern');
          re.write(part.substring(i, end + 1));
          i = end;
        case r'\' when i + 1 < part.length:
          re.write(RegExp.escape(part[++i]));
        default:
          re.write(RegExp.escape(c));
      }
    }
    return RegExp('$re\$');
  }
}

/// Translates the files of a view when they are used. What the view defines wins over the files after it,
/// so a page can fill a `{{block}}` of its layout.
class _ViewLoader implements TemplateLoader {
  _ViewLoader(this._files, this._functions);

  final Map<String, String> _files;
  final Set<String> _functions;
  final Map<String, String> _templates = <String, String>{};

  @override
  String? load(String name) {
    final String? source = _templates.containsKey(name) ? null : _files[name];
    if (source != null) {
      final Map<String, String> found = <String, String>{};
      translateTemplate(name, source, found, _functions);
      found.forEach((String k, String v) => _templates.putIfAbsent(k, () => v));
    }
    return _templates[name];
  }
}
