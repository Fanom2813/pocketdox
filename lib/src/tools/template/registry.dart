// Ported from: tools/template/registry.go
/// A thin wrapper around a port of Go's `html/template` that implements a
/// convenient registry to load and cache templates on the fly.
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

import 'package:path/path.dart' as p;

import '../errors.dart';
import '../store/store.dart';
import 'exec.dart';
import 'parse.dart';
import 'renderer.dart';

export 'exec.dart' show HTML, TemplateObject;
export 'parse.dart' show TemplateException;
export 'renderer.dart' show Renderer;

/// A templates registry of one isolate.
///
/// Use the `load*` methods to load templates into the registry.
class Registry {
  Registry({this.embedded = const <String, String>{}});

  /// Files that are part of the program, by their normalized path.
  final Map<String, String> embedded;

  /// The parsed templates. (Public for the tests.)
  final Store<String, Renderer> cache = Store<String, Renderer>();

  final Map<String, Function> _funcs = <String, Function>{
    // unescaped HTML
    'raw': (Object? str) => switch (str) {
      final String s => HTML(s),
      final HTML s => s,
      null => throw const TemplateException('invalid value; expected string'),
      _ => throw TemplateException(
        'wrong type for value; expected string; got ${str.runtimeType}',
      ),
    },
  };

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

  /// [loadFiles] for the JS `$template`, whose calls can not wait. Only the
  /// first load of a files set reads them.
  Renderer loadFilesSync(List<String> filenames) {
    final String key = filenames.join(',');
    return cache.getOrSet(
      key,
      () => _guard(() {
        if (filenames.isEmpty) {
          throw const TemplateException(
            'html/template: no files named in call to ParseFiles',
          );
        }
        return _build(filenames, <String>[
          for (final String f in filenames) embedded[p.normalize(f)] ?? File(f).readAsStringSync(),
        ]);
      }),
    );
  }

  /// Caches (if not already) the specified inline string as a single template
  /// and returns a ready to use [Renderer] instance.
  Renderer loadString(String text) => cache.getOrSet(
    text, // the text is the key
    () => _guard(() => _build(const <String>[''], <String>[text])),
  );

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
    Future<ParsedTemplate> Function() load,
  ) async {
    Renderer found;
    try {
      found = Renderer(template: await load());
    } catch (e) {
      found = Renderer(parseError: e);
    }
    cache.set(key, found);
    return found;
  }

  static Renderer _guard(ParsedTemplate Function() load) {
    try {
      return Renderer(template: load());
    } catch (e) {
      return Renderer(parseError: e);
    }
  }

  ParsedTemplate _build(List<String> files, List<String> sources) {
    final ParsedTemplate t = ParsedTemplate(
      p.basename(files.first),
      Map<String, Function>.of(_funcs),
    );
    for (int i = 0; i < files.length; i++) {
      t.parse(p.basename(files[i]), sources[i]);
    }
    return t;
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
