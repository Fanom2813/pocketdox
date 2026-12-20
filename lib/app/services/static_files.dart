// Ported from: apis/base.go (Static and its helpers)
// Ported from: tools/router/event.go (FileFS)
//
// Go serves from any fs.FS. Here that is [StaticFiles]: a directory, or the Dashboard inside of the program.
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/filesystem/serve_content.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/router/event.dart';

/// StaticWildcardParam is the name of Static handler wildcard parameter.
const String staticWildcardParam = 'path';

/// The files of a [staticFiles] handler. The names have "/" between the parts, and "." is the root.
abstract interface class StaticFiles {
  /// Whether [name] is a directory, or null when it does not exist.
  FutureOr<bool?> isDirectory(String name);

  /// The names of the files in the directory [dir].
  FutureOr<List<String>> names(String dir);

  /// Sends a file, or the index.html of a directory. Throws when there is none.
  Future<void> serve(RequestEvent e, String name);
}

/// The files of a directory.
class DirFiles implements StaticFiles {
  const DirFiles(this.dir);

  final String dir;

  @override
  Future<bool?> isDirectory(String name) async => switch (await FileSystemEntity.type(p.join(dir, name))) {
    FileSystemEntityType.notFound => null,
    final FileSystemEntityType t => t == FileSystemEntityType.directory,
  };

  @override
  Future<List<String>> names(String dir) async => <String>[
    await for (final FileSystemEntity f in Directory(p.join(this.dir, dir)).list())
      if (f is File) p.basename(f.path),
  ];

  @override
  Future<void> serve(RequestEvent e, String name) => e.fileFS(dir, name);
}

extension EventFileFS on RequestEvent {
  /// FileFS serves the specified filename from [dir].
  ///
  /// It is similar to echo.FileFS for consistency with earlier versions.
  Future<void> fileFS(String dir, String filename) async {
    if (!_validPath(filename)) throw errFileNotFound();
    File file = File(p.join(dir, filename));
    FileStat stat = await file.stat();

    // if it is a directory try to open its index.html file
    if (stat.type == FileSystemEntityType.directory) {
      file = File(p.join(dir, filename, indexPage));
      stat = await file.stat();
    }
    if (stat.type != FileSystemEntityType.file) throw errFileNotFound();

    await serveContent(
      response,
      this.request,
      p.basename(file.path),
      stat.modified,
      stat.size,
      (int start, int? end) => file.openRead(start, end),
    );
  }
}

/// The same check as Go's fs.ValidPath: no "..", no empty parts, not absolute.
bool _validPath(String name) =>
    name == '.' ||
    (!name.contains('\u0000') &&
        !(Platform.isWindows && (name.contains(r'\') || name.contains(':'))) &&
        name.split('/').every((String s) => s != '' && s != '.' && s != '..'));

/// Static is a handler function to serve static directory content from [dir].
///
/// If a file resource is missing and indexFallback is true, the request
/// will be forwarded to the base index.html (useful for SPA with pretty urls).
///
/// NB! Expects the route to have a "{path...}" wildcard parameter.
///
/// Special redirects:
///   - if "path" is a file that ends in index.html, it is redirected to its non-index.html version (eg. /test/index.html -> /test/)
///   - if "path" is a directory that has index.html, the index.html file is rendered,
///     otherwise if missing - returns 404 or fallback to the root index.html if indexFallback is true
///
/// Example:
///
///	router.get('/files/{path...}', static('./pb_public', indexFallback: false))
FutureOr<void> Function(RequestEvent e) static(String dir, {bool indexFallback = false}) =>
    staticFiles(DirFiles(dir), indexFallback: indexFallback);

/// Like [static], for any [files].
FutureOr<void> Function(RequestEvent e) staticFiles(StaticFiles files, {bool indexFallback = false}) => (
  RequestEvent e,
) async {
  // disable the activity logger to avoid flooding with messages
  //
  // note: errors are still logged
  if (e.get(requestEventKeySkipSuccessActivityLog) == null) {
    e.set(requestEventKeySkipSuccessActivityLog, true);
  }

  String filename = e.pathValue(staticWildcardParam);
  if (filename.startsWith('/')) filename = filename.substring(1);
  filename = p.posix.normalize(filename);

  Future<void> missing() {
    if (indexFallback && filename != indexPage) return files.serve(e, indexPage);
    throw errFileNotFound();
  }

  // eagerly check for directory traversal
  if (!_validPath(filename)) return missing();

  final bool? isDirectory = await files.isDirectory(filename);
  if (isDirectory == null) return missing();

  final String urlPath = e.uri.path;
  if (isDirectory) {
    // redirect to a canonical dir url, aka. with trailing slash
    if (!urlPath.endsWith('/')) return e.redirect(301, _safeRedirectPath('$urlPath/'));
  } else if (urlPath.endsWith('/')) {
    // redirect to a non-trailing slash file route
    final String trimmed = urlPath.replaceFirst(RegExp(r'/+$'), '');
    if (trimmed != '') return e.redirect(301, _safeRedirectPath(trimmed));
  } else if (urlPath.endsWith(indexPage)) {
    // redirect without the index.html
    return e.redirect(301, _safeRedirectPath(urlPath.substring(0, urlPath.length - indexPage.length)));
  }

  try {
    await files.serve(e, filename);
  } on ApiError {
    return missing();
  }
};

/// safeRedirectPath normalizes the path string by replacing all beginning slashes
/// (`\\`, `//`, `\/`) with a single forward slash to prevent open redirect attacks
String _safeRedirectPath(String path) => path.replaceFirst(RegExp(r'^[\\/]{2}[\\/]*'), '/');
