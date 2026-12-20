// Ported from: ui/embed.go
//
// Like in Go the Dashboard is inside of the program (see native/pd_ui.c). The files are compressed already, so a
// browser gets them as they are.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:pocketdox/app/services/static_files.service.dart';
import '../core/event_request.dart';
import '../native/bindings.dart';
import '../tools/filesystem/serve_content.dart';
import '../tools/router/event.dart';

/// The Dashboard files, or null without them (Go: ui.DistDirFS, mutable to mock the no_ui build).
/// The env variable PB_UI_DIST takes them from a directory instead,
/// eg. for work on the Dashboard itself.
StaticFiles? dashboard = () {
  final String dir = Platform.environment['PB_UI_DIST'] ?? '';
  if (dir != '') return File(p.join(dir, 'index.html')).existsSync() ? DirFiles(dir) : null;
  final _EmbeddedFiles files = _EmbeddedFiles();
  return files._files.isEmpty ? null : files;
}();

typedef _Entry = ({int size, Uint8List gz});

class _EmbeddedFiles implements StaticFiles {
  _EmbeddedFiles() {
    final int total = uiData().cast<Uint32>().value;
    final Uint8List all = uiData().asTypedList(total);
    final ByteData numbers = ByteData.sublistView(all);
    int at = 4;
    int next() {
      final int n = numbers.getUint32(at, Endian.little);
      at += 4;
      return n;
    }

    for (int count = next(); count > 0; count--) {
      final int nameLen = next(), size = next(), gzLen = next();
      final String name = utf8.decode(Uint8List.sublistView(all, at, at += nameLen));
      _files[name] = (size: size, gz: Uint8List.sublistView(all, at, at += gzLen));
      for (String d = p.posix.dirname(name); _dirs.add(d); d = p.posix.dirname(d)) {}
    }
  }

  final Map<String, _Entry> _files = <String, _Entry>{};
  final Set<String> _dirs = <String>{};

  @override
  bool? isDirectory(String name) => _dirs.contains(name) ? true : (_files.containsKey(name) ? false : null);

  @override
  List<String> names(String dir) => <String>[
    for (final String f in _files.keys)
      if (p.posix.dirname(f) == dir) p.posix.basename(f),
  ];

  @override
  Future<void> serve(RequestEvent e, String name) async {
    String file = name;
    if (_dirs.contains(name)) file = p.posix.normalize(p.posix.join(name, indexPage));
    final _Entry? f = _files[file];
    if (f == null) throw errFileNotFound();

    // the gzip middleware leaves a compressed body alone
    final bool asIs =
        e.request.method != 'HEAD' &&
        e.requestHeader('accept-encoding').contains('gzip') &&
        e.requestHeader('range') == '';
    if (asIs) e.response.header().set('Content-Encoding', 'gzip');
    await serveContent(e.response, e.request, p.posix.basename(file), null, f.size, (int start, int? end) {
      if (asIs) return Stream<List<int>>.value(f.gz);
      return Stream<List<int>>.value(Uint8List.sublistView(gzip.decode(f.gz) as Uint8List, start, end));
    });
  }
}
