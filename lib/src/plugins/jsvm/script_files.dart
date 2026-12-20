// Ported from: plugins/jsvm/jsvm.go (filesContent), and the module resolution of Node.js for require() and import.
//
// The modules are read with the functions that block: QuickJS needs them in the middle of linking, and a module
// is read only once, nearly always at the start.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/errors.dart';

/// The files of the hooks and migrations, on the disk or inside of the program.
class ScriptFiles {
  ScriptFiles(this._bases, [this.embedded = const <String, String>{}]);

  /// Where a script without a folder of its own looks for modules.
  final List<String> _bases;

  /// Absolute path -> content.
  final Map<String, String> embedded;

  bool _isFile(String path) => embedded.containsKey(path) || FileSystemEntity.isFileSync(path);

  String read(String path) => embedded[path] ?? File(path).readAsStringSync();

  /// Returns all direct files within the specified dir and their content, sorted by their names.
  ///
  /// If the directory is missing or no files matching the pattern were found, it returns an empty map and no error.
  Future<Map<String, String>> direct(String dir, String pattern) async {
    final RegExp exp = RegExp(pattern);
    final List<String> paths = <String>[
      for (final String path in embedded.keys)
        if (p.equals(p.dirname(path), dir)) path,
      if (await Directory(dir).exists())
        await for (final FileSystemEntity e in Directory(dir).list())
          if (e is File) e.path,
    ]..sort();
    return <String, String>{
      for (final String path in paths)
        if (exp.hasMatch(p.basename(path))) p.basename(path): embedded[path] ?? await File(path).readAsString(),
    };
  }

  /// Finds a module like Node.js: the path itself, with an extension, or a folder; names without a path are in the
  /// node_modules of the folder or of one above it. Returns the file and its folder.
  List<String> resolve(String name, String from, {bool esm = false}) {
    if (name.startsWith('file://')) name = Uri.parse(name).toFilePath();
    final bool isPath = p.isAbsolute(name) || RegExp(r'^\.{1,2}(/|\\|$)').hasMatch(name);
    for (final String base in from != '' ? <String>[from] : _bases) {
      final String? file = isPath ? _module(p.normalize(p.join(base, name)), esm) : _package(base, name, esm);
      if (file != null) return <String>[file, p.dirname(file)];
    }
    throw AppError("Invalid module: cannot find module '$name'");
  }

  String? _package(String base, String name, bool esm) {
    final List<String> parts = name.split('/');
    final int n = name.startsWith('@') && parts.length > 1 ? 2 : 1;
    final String sub = parts.skip(n).join('/');
    for (String dir = base; ; dir = p.dirname(dir)) {
      final String package = p.joinAll(<String>[dir, 'node_modules', ...parts.take(n)]);
      final Object? exports = _json(package)?['exports'];
      if (exports != null) {
        final String? target = _exported(exports, sub == '' ? '.' : './$sub', esm);
        if (target != null) return _file(p.normalize(p.join(package, target)));
      } else {
        final String? file = _module(p.join(package, sub == '' ? null : sub), esm);
        if (file != null) return file;
      }
      if (dir == p.dirname(dir)) return null;
    }
  }

  Map<String, Object?>? _json(String dir) {
    final String path = p.join(dir, 'package.json');
    if (!_isFile(path)) return null;
    try {
      final Object? json = jsonDecode(read(path));
      return json is Map<String, Object?> ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// The target of [sub] (eg. `.` or `./lib/a.js`) in the "exports" of a package.json.
  static String? _exported(Object exports, String sub, bool esm) {
    String? pick(Object? v) {
      switch (v) {
        case String():
          return v;
        case List<Object?>():
          return v.map(pick).nonNulls.firstOrNull;
        case Map<String, Object?>():
          for (final MapEntry<String, Object?> e in v.entries) {
            if (e.key != 'default' && e.key != (esm ? 'import' : 'require')) continue;
            final String? found = pick(e.value);
            if (found != null) return found;
          }
      }
      return null;
    }

    if (exports is! Map<String, Object?> || !exports.keys.any((String k) => k.startsWith('.'))) {
      return sub == '.' ? pick(exports) : null;
    }
    if (exports.containsKey(sub)) return pick(exports[sub]);
    for (final MapEntry<String, Object?> e in exports.entries) {
      final int star = e.key.indexOf('*');
      if (star < 0) continue;
      final String start = e.key.substring(0, star), end = e.key.substring(star + 1);
      if (sub.length < start.length + end.length || !sub.startsWith(start) || !sub.endsWith(end)) continue;
      return pick(e.value)?.replaceAll('*', sub.substring(start.length, sub.length - end.length));
    }
    return null;
  }

  String? _file(String path) {
    for (final String end in const <String>['', '.js', '.json', '.cjs', '.mjs']) {
      if (_isFile('$path$end')) return '$path$end';
    }
    return null;
  }

  String? _module(String path, bool esm) {
    final String? found = _file(path);
    if (found != null) return found;
    final Map<String, Object?>? json = _json(path);
    for (final Object? main in <Object?>[if (esm) json?['module'], json?['main']]) {
      if (main is! String) continue;
      final String at = p.normalize(p.join(path, main));
      final String? file = _file(at) ?? _file(p.join(at, 'index'));
      if (file != null) return file;
    }
    return _file(p.join(path, 'index'));
  }
}
