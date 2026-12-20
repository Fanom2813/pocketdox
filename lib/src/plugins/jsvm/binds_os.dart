// Ported from: plugins/jsvm/binds.go (BindOS, BindFilepath, BindFilesystem, BindHTTP)
// Ported from: plugins/jsvm/form_data.go (toMultipart)
// ignore_for_file: always_specify_types
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show RequestFile;
import 'package:path/path.dart' as p;

import '../../core/errors.dart';
import '../../tools/cast.dart';
import '../../tools/filesystem/filesystem.dart' as filesystem;
import '../../tools/osutils/osutils.dart';
import '../../tools/router/response.dart';
import '../../tools/security/security.dart' as security;
import 'binds.dart';
import 'binds_events.dart';
import 'host.dart';

/// Something that a script can read, like an io.Reader. [open] gives the content from its start.
class ReaderOf {
  ReaderOf(this.open);

  final Stream<List<int>> Function() open;
}

/// A string, bytes or any reader as a stream.
Stream<List<int>> openReader(Object? v) => switch (v) {
  null => const Stream<List<int>>.empty(),
  final Uint8List b => Stream<List<int>>.value(b),
  final String s => Stream<List<int>>.value(utf8.encode(s)),
  final ReaderOf r => r.open(),
  final filesystem.Reader r => r.open(),
  final filesystem.FileReader r => r.open(),
  final filesystem.File f => f.reader.open(),
  final RequestFile f => filesystem.MultipartReader(f).open(),
  final GoFile f => f.read(),
  final List<Object?> l => Stream<List<int>>.value(<int>[for (final Object? x in l) toInt(x)]),
  _ => throw const AppError('expected a reader, a string or bytes'),
};

/// Up to [max] bytes of a reader.
Future<Uint8List> _read(Stream<List<int>> s, int max) async {
  final BytesBuilder out = BytesBuilder(copy: false);
  await for (final List<int> chunk in s) {
    out.add(chunk);
    if (out.length >= max) break;
  }
  final Uint8List b = out.takeBytes();
  return b.length > max ? Uint8List.sublistView(b, 0, max) : b;
}

// -------------------------------------------------------------------
// files
// -------------------------------------------------------------------

/// Runs a file operation, with errors like the ones of Go.
Future<T> _io<T>(String op, String path, Future<T> Function() run) async {
  try {
    return await run();
  } on FileSystemException catch (e) {
    final String why = e.osError?.message ?? e.message;
    throw AppError('$op $path: ${why == '' ? 'failed' : '${why[0].toLowerCase()}${why.substring(1)}'}');
  }
}

/// What os.DirFS gives.
class DirFS {
  const DirFS(this.dir);

  final String dir;
}

/// An os.FileInfo, also used for an fs.DirEntry.
class GoFileInfo {
  GoFileInfo(this.name, this.stat);

  final String name;
  final FileStat stat;

  bool get isDir => stat.type == FileSystemEntityType.directory;

  /// The mode bits like in Go.
  int get mode =>
      (stat.mode & 0x1FF) | (isDir ? 0x80000000 : 0) | (stat.type == FileSystemEntityType.link ? 0x8000000 : 0);

  static Future<GoFileInfo> of(String path, {bool link = false}) => _io('stat', path, () async {
    final FileSystemEntityType type = await FileSystemEntity.type(path, followLinks: !link);
    if (type == FileSystemEntityType.notFound) throw _notFound(path);
    return GoFileInfo(p.basename(path), await FileStat.stat(path));
  });
}

FileSystemException _notFound(String path) =>
    FileSystemException('', path, OSError('no such file or directory', 2));

/// An os.File.
class GoFile {
  GoFile(this.path, this._file);

  final String path;
  final RandomAccessFile _file;

  Stream<List<int>> read() async* {
    while (true) {
      final Uint8List b = await _file.read(65536);
      if (b.isEmpty) return;
      yield b;
    }
  }

  Future<int> write(List<int> b) async {
    await _io('write', path, () => _file.writeFrom(b));
    return b.length;
  }

  Future<void> close() => _io('close', path, _file.close);
}

/// An os.Root: files below [dir], and nothing outside, not even through links.
class GoRoot {
  GoRoot(this.dir);

  final String dir;

  Future<String> path(String op, String name) async {
    Never escapes() => throw AppError('$op $name: path escapes from parent');
    final String clean = p.normalize(name);
    if (name == '' || p.isAbsolute(clean) || p.split(clean).first == '..') escapes();
    final String root = await _io(op, dir, () => Directory(dir).resolveSymbolicLinks());
    final String full = p.join(root, clean);
    // the part that exists must not lead outside
    String check = full;
    while (check != root && await FileSystemEntity.type(check, followLinks: false) == FileSystemEntityType.notFound) {
      check = p.dirname(check);
    }
    if (check != root) {
      final String real;
      try {
        real = await File(check).resolveSymbolicLinks();
      } on FileSystemException {
        escapes(); // (a link to nothing)
      }
      if (!p.isWithin(root, real)) escapes();
    }
    return full;
  }
}

const int _writeOnly = 1, _readWrite = 2;
// (the flags differ between the systems: O_APPEND, O_CREATE, O_TRUNC)
final int _append = Platform.isLinux ? 0x400 : 0x8;
final int _create = Platform.isLinux ? 0x40 : 0x200;
final int _truncate = Platform.isLinux ? 0x200 : 0x400;

Future<GoFile> _open(String path, {int flag = 0}) => _io('open', path, () async {
  if (flag & (_writeOnly | _readWrite) == 0) {
    if (await FileSystemEntity.isDirectory(path)) {
      throw FileSystemException('', path, const OSError('is a directory', 21));
    }
    return GoFile(path, await File(path).open());
  }
  final File f = File(path);
  if (flag & _create == 0 && !await f.exists()) throw _notFound(path);
  final bool only = flag & _writeOnly != 0;
  final FileMode mode = flag & _truncate != 0
      ? (only ? FileMode.writeOnly : FileMode.write)
      : (only ? FileMode.writeOnlyAppend : FileMode.append);
  final RandomAccessFile r = await f.open(mode: mode);
  if (flag & (_append | _truncate) == 0) await r.setPosition(0);
  return GoFile(path, r);
});

Future<void> _chmod(String path, int mode) async {
  if (Platform.isWindows || mode == 0) return;
  final ProcessResult r = await Process.run('chmod', [mode.toRadixString(8), path]);
  if (r.exitCode != 0) throw AppError('chmod $path: ${'${r.stderr}'.trim()}');
}

Future<void> _writeFile(String path, List<int> data, int mode) => _io('open', path, () async {
  final File f = File(path);
  final bool isNew = !await f.exists();
  await f.writeAsBytes(data);
  // (0666 and 0644 are what a new file has)
  if (isNew && mode != 0 && mode != 0x1A4 && mode != 0x1B6) await _chmod(path, mode);
});

Future<void> _mkdir(String path, int mode, {bool all = false}) => _io('mkdir', path, () async {
  if (all ? await Directory(path).exists() : false) return;
  if (!all && await FileSystemEntity.type(path) != FileSystemEntityType.notFound) {
    throw FileSystemException('', path, const OSError('file exists', 17));
  }
  await Directory(path).create(recursive: all);
  if (mode != 0 && mode != 0x1FF && mode != 0x1ED) await _chmod(path, mode);
});

Future<void> _remove(String path) => _io('remove', path, () async {
  switch (await FileSystemEntity.type(path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      throw _notFound(path);
    case FileSystemEntityType.directory:
      await Directory(path).delete();
    case FileSystemEntityType.link:
      await Link(path).delete();
    default:
      await File(path).delete();
  }
});

Future<void> _removeAll(String path) => _io('unlinkat', path, () async {
  switch (await FileSystemEntity.type(path, followLinks: false)) {
    case FileSystemEntityType.notFound:
      return;
    case FileSystemEntityType.directory:
      await Directory(path).delete(recursive: true);
    case FileSystemEntityType.link:
      await Link(path).delete();
    default:
      await File(path).delete();
  }
});

Future<void> _rename(String from, String to) => _io('rename', from, () async {
  switch (await FileSystemEntity.type(from, followLinks: false)) {
    case FileSystemEntityType.directory:
      await Directory(from).rename(to);
    case FileSystemEntityType.link:
      await Link(from).rename(to);
    default:
      await File(from).rename(to);
  }
});

Future<List<GoFileInfo>> _readDir(String path) => _io('open', path, () async {
  final List<GoFileInfo> out = [
    await for (final FileSystemEntity e in Directory(path).list(followLinks: false))
      GoFileInfo(p.basename(e.path), await e.stat()),
  ];
  return out..sort((a, b) => a.name.compareTo(b.name));
});

// -------------------------------------------------------------------
// commands
// -------------------------------------------------------------------

/// An exec.Cmd.
class GoCmd {
  GoCmd(String name, this.args) : path = name {
    args.insert(0, name);
  }

  String path;
  List<String> args;
  List<String> env = <String>[];
  String dir = '';
  Object? stdin;
  Process? process;
  int? code;
  bool waited = false;
  Future<int>? _exit;
  final List<Future<void>> _pipes = <Future<void>>[];
  bool _stdoutPiped = false, _stderrPiped = false;
  final StreamController<List<int>> _stdout = StreamController<List<int>>();
  final StreamController<List<int>> _stderr = StreamController<List<int>>();
  BytesBuilder? outTo, errTo;

  Future<void> start() async {
    if (process != null) throw const AppError('exec: already started');
    final Process proc;
    try {
      proc = process = await Process.start(
        path,
        args.sublist(1),
        workingDirectory: dir == '' ? null : dir,
        environment: env.isEmpty
            ? environment
            : {
                for (final String e in env)
                  if (e.indexOf('=') case final int i when i > 0) e.substring(0, i): e.substring(i + 1),
              },
        includeParentEnvironment: false,
      );
    } on ProcessException catch (e) {
      throw AppError(
        path.contains('/') || e.errorCode != 2
            ? 'fork/exec $path: ${e.message.toLowerCase()}'
            : 'exec: "$path": executable file not found in \$PATH',
      );
    }
    _exit = proc.exitCode;
    _pipes
      ..add(_take(proc.stdout, _stdoutPiped ? _stdout : null, outTo))
      ..add(_take(proc.stderr, _stderrPiped ? _stderr : null, errTo));
    if (stdin != const _Pipe()) {
      unawaited(
        // (a command can end before it has read everything)
        proc.stdin.addStream(openReader(stdin)).then((_) => proc.stdin.close()).catchError((Object _) => null),
      );
    }
  }

  static Future<void> _take(Stream<List<int>> from, StreamController<List<int>>? pipe, BytesBuilder? to) async {
    if (pipe != null) return pipe.addStream(from).then((_) => unawaited(pipe.close()));
    await from.forEach((b) => to?.add(b));
  }

  Future<void> wait() async {
    final Future<int>? exit = _exit;
    if (exit == null) throw const AppError('exec: not started');
    if (waited) throw const AppError('exec: Wait was already called');
    waited = true;
    final int c = code = await exit;
    if (!_stdoutPiped && !_stderrPiped) await Future.wait(_pipes);
    if (c != 0) throw AppError(status);
  }

  String get status => (code ?? 0) < 0 ? 'signal: ${_signals[-code!] ?? -code!}' : 'exit status $code';
  static const Map<int, String> _signals = {1: 'hangup', 2: 'interrupt', 9: 'killed', 15: 'terminated'};

  Future<void> run() => start().then((_) => wait());

  Future<Uint8List> output({bool both = false}) async {
    final BytesBuilder out = outTo = BytesBuilder();
    if (both) errTo = out;
    await run();
    return out.takeBytes();
  }

  ReaderOf pipe({bool err = false}) {
    if (process != null) throw const AppError('exec: StdoutPipe after process started');
    err ? _stderrPiped = true : _stdoutPiped = true;
    return ReaderOf(() => (err ? _stderr : _stdout).stream);
  }
}

class _Pipe {
  const _Pipe();
}

/// The stdin of a command that a script writes to.
class GoPipe {
  GoPipe(this._cmd);

  final GoCmd _cmd;

  IOSink get sink => _cmd.process?.stdin ?? (throw const AppError('exec: not started'));
}

// -------------------------------------------------------------------
// paths, like path/filepath
// -------------------------------------------------------------------

final String _sep = Platform.pathSeparator;

String _clean(String s) => s == '' ? '.' : p.normalize(s);

String _base(String s) {
  if (s == '') return '.';
  while (s.length > 1 && s.endsWith(_sep)) {
    s = s.substring(0, s.length - 1);
  }
  return s == _sep ? s : s.substring(s.lastIndexOf(_sep) + 1);
}

String _ext(String s) {
  final String name = s.substring(s.lastIndexOf(_sep) + 1);
  final int i = name.lastIndexOf('.');
  return i < 0 ? '' : name.substring(i);
}

RegExp _glob(String pattern) {
  final StringBuffer out = StringBuffer('^');
  for (int i = 0; i < pattern.length; i++) {
    final String c = pattern[i];
    switch (c) {
      case '*':
        out.write('[^/]*');
      case '?':
        out.write('[^/]');
      case '[':
        final int end = pattern.indexOf(']', i + 1);
        if (end < 0) throw const AppError('syntax error in pattern');
        out.write('[${pattern.substring(i + 1, end).replaceAll('[', r'\[')}]');
        i = end;
      case r'\' when i + 1 < pattern.length:
        out.write(RegExp.escape(pattern[++i]));
      default:
        out.write(RegExp.escape(c));
    }
  }
  return RegExp('$out\$', dotAll: true, unicode: true);
}

Future<List<String>> _globFiles(String pattern) async {
  List<String> found = [pattern.startsWith(_sep) ? _sep : ''];
  for (final String part in pattern.split(_sep).where((s) => s != '')) {
    final RegExp? re = part.contains(RegExp(r'[*?\[\\]')) ? _glob(part) : null;
    final List<String> next = [];
    for (final String dir in found) {
      if (re == null) {
        final String path = p.join(dir, part);
        if (await FileSystemEntity.type(path) != FileSystemEntityType.notFound) next.add(path);
        continue;
      }
      final Directory d = Directory(dir == '' ? '.' : dir);
      if (!await d.exists()) continue;
      final List<String> names = [await for (final e in d.list(followLinks: false)) p.basename(e.path)]..sort();
      next.addAll(names.where(re.hasMatch).map((n) => p.join(dir, n)));
    }
    found = next;
  }
  return found;
}

/// Calls [f] for [path] and everything below it, in the order of the names.
Future<void> _walk(String path, JsFunction f, {GoFileInfo? known}) async {
  final GoFileInfo info;
  try {
    info = known ?? await GoFileInfo.of(path, link: true);
  } on AppError catch (e) {
    await callChecked(f, [path, null, e]);
    return;
  }
  await callChecked(f, [path, info, null]);
  if (!info.isDir) return;
  final List<GoFileInfo> entries;
  try {
    entries = await _readDir(path);
  } on AppError catch (e) {
    await callChecked(f, [path, info, e]);
    return;
  }
  for (final GoFileInfo e in entries) {
    await _walk(p.join(path, e.name), f, known: e);
  }
}

// -------------------------------------------------------------------
// http
// -------------------------------------------------------------------

/// What `$http.send` gives.
class HTTPResult {
  HTTPResult(this.statusCode, this.headers, this.cookies, this.body);

  final int statusCode;
  final Map<String, List<String>> headers;
  final Map<String, Cookie> cookies;
  final Uint8List body;

  Object? json() {
    if (body.isEmpty) return null;
    try {
      final Object? v = jsonDecode(utf8.decode(body));
      return v;
    } on FormatException {
      return null;
    }
  }
}

final HttpClient _http = HttpClient()
  ..connectionTimeout = const Duration(seconds: 30)
  ..userAgent = 'Go-http-client/1.1';

Future<HTTPResult> _send(Map<String, Object?> m) {
  final int timeout = toInt(m['timeout']);
  HttpClientRequest? open;
  final Duration limit = Duration(seconds: timeout <= 0 ? 120 : timeout);
  final Future<HTTPResult> work = _exchange(m, (r) => open = r);
  return work.timeout(
    limit,
    onTimeout: () {
      work.ignore();
      open?.abort();
      throw AppError('${m['method']} "${m['url']}": context deadline exceeded');
    },
  );
}

Future<HTTPResult> _exchange(Map<String, Object?> m, void Function(HttpClientRequest r) onOpen) async {
  String method = toStringValue(m['method']).toUpperCase();
  final Uri? first = Uri.tryParse(toStringValue(m['url']));
  if (first == null || !const {'http', 'https'}.contains(first.scheme) || first.host == '') {
    throw AppError('$method "${m['url']}": unsupported protocol scheme "${first?.scheme ?? ''}"');
  }
  Uri url = first;
  final Map<String, String> headers = {
    for (final e in (m['headers'] as Map<String, Object?>? ?? const <String, Object?>{}).entries)
      e.key.toLowerCase(): toStringValue(e.value),
  };

  // legacy json body data
  final Object? raw = m['body'];
  List<int>? body;
  Stream<List<int>>? stream;
  int length = -1;
  if (m['data'] != null) {
    body = utf8.encode(jsonEncode(m['data']));
  } else if (m['form'] case final List<Object?> form) {
    final MultipartBody mp = await MultipartBody.of([for (final Object? e in form) e! as List<Object?>]);
    stream = mp.read();
    length = mp.length;
    // set the explicit content type
    // (overwriting the user provided header value if any)
    headers['content-type'] = mp.contentType;
  } else if (raw is String) {
    body = utf8.encode(raw);
  } else if (raw is Uint8List) {
    body = raw;
  } else if (raw != null) {
    stream = openReader(raw);
  }

  for (int hop = 0; ; hop++) {
    final HttpClientResponse res;
    try {
      final HttpClientRequest r = await _http.openUrl(method, url);
      onOpen(r);
      r.followRedirects = false;
      headers.forEach((k, v) {
        if (k != 'host' && k != 'content-length') r.headers.set(k, v);
      });
      if (stream != null) {
        // (a GET has no body by default)
        r.headers.chunkedTransferEncoding = length < 0;
        r.contentLength = length;
        await r.addStream(stream);
      } else {
        if (body != null || (method != 'GET' && method != 'HEAD')) r.contentLength = body?.length ?? 0;
        if (body != null) r.add(body);
      }
      res = await r.close();
    } on SocketException catch (e) {
      throw AppError('$method "$url": ${(e.osError?.message ?? e.message).toLowerCase()}');
    } on HandshakeException catch (e) {
      throw AppError('$method "$url": tls: ${e.message}');
    } on HttpException catch (e) {
      throw AppError('$method "$url": ${e.message}');
    }

    final String? location = res.headers.value('location');
    final bool keep = res.statusCode == 307 || res.statusCode == 308;
    if (location != null && (keep || const {301, 302, 303}.contains(res.statusCode)) && !(keep && stream != null)) {
      await res.drain<void>();
      if (hop >= 10) throw AppError('$method "$url": stopped after 10 redirects');
      final Uri next = url.resolve(location);
      if (!const {'http', 'https'}.contains(next.scheme)) {
        throw AppError('$method "$next": unsupported protocol scheme "${next.scheme}"');
      }
      if (next.host != url.host && !next.host.endsWith('.${url.host}')) {
        const ['authorization', 'www-authenticate', 'cookie', 'cookie2'].forEach(headers.remove);
      }
      url = next;
      if (!keep) {
        if (method != 'GET' && method != 'HEAD') method = 'GET';
        body = null;
        stream = null;
        headers.remove('content-type');
      }
      continue;
    }

    final Map<String, List<String>> out = {};
    res.headers.forEach((k, v) => out[canonicalHeader(k)] = v);
    if (res.compressionState == HttpClientResponseCompressionState.decompressed) {
      out
        ..remove('Content-Encoding')
        ..remove('Content-Length');
    }
    final Map<String, Cookie> cookies = {};
    for (final String s in res.headers['set-cookie'] ?? const <String>[]) {
      try {
        final Cookie c = Cookie.fromSetCookieValue(s);
        cookies[c.name] = c;
      } on Exception {
        // Go leaves out the bad ones too
      }
    }
    final BytesBuilder all = BytesBuilder(copy: false);
    await res.forEach(all.add);
    return HTTPResult(res.statusCode, out, cookies, all.takeBytes());
  }
}

/// A multipart body of the entries of a FormData.
class MultipartBody {
  MultipartBody._(this._parts);

  final List<(List<int>, Object?)> _parts;
  final String boundary = security.pseudorandomString(60);

  String get contentType => 'multipart/form-data; boundary=$boundary';

  static Future<MultipartBody> of(List<List<Object?>> entries) async {
    String quote(String s) => s.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return MultipartBody._([
      for (final List<Object?> e in entries)
        switch (e[1]) {
          final filesystem.File f => (
            utf8.encode(
              'Content-Disposition: form-data; name="${quote('${e[0]}')}"; filename="${quote(f.originalName)}"\r\n'
              'Content-Type: application/octet-stream\r\n\r\n',
            ),
            f,
          ),
          final Object? v => (
            utf8.encode('Content-Disposition: form-data; name="${quote('${e[0]}')}"\r\n\r\n'),
            toStringValue(v),
          ),
        },
    ]);
  }

  /// The size of the body, -1 when a file does not know its own.
  int get length {
    int n = boundary.length + 8;
    for (int i = 0; i < _parts.length; i++) {
      final (List<int> head, Object? value) = _parts[i];
      if (value is filesystem.File && value.size <= 0) return -1;
      n += (i == 0 ? 4 : 6) + boundary.length + head.length;
      n += value is filesystem.File ? value.size : utf8.encode(value! as String).length;
    }
    return n;
  }

  Stream<List<int>> read() async* {
    bool isFirst = true;
    for (final (List<int> head, Object? value) in _parts) {
      yield utf8.encode('${isFirst ? '' : '\r\n'}--$boundary\r\n');
      isFirst = false;
      yield head;
      yield* openReader(value);
    }
    yield utf8.encode('\r\n--$boundary--\r\n');
  }
}

// -------------------------------------------------------------------

final List<HostType<Object>> osTypes = <HostType<Object>>[
  HostType<HTTPResult>(
    'HTTPResponse',
    props: {
      'statusCode': ((r) => r.statusCode, null),
      '~headers': ((r) => r.headers, null),
      '~cookies': ((r) => r.cookies, null),
      '~json': ((r) => r.json(), null),
      '~raw': ((r) => utf8.decode(r.body, allowMalformed: true), null),
      '~body': ((r) => r.body, null),
    },
  ),
  HostType<ReaderOf>(
    'Reader',
    methods: {'__read': (r, a) => _read(r.open(), a.integer(0)), 'close': (r, a) => null},
    json: (r) => const <String, Object?>{},
  ),
  HostType<filesystem.File>(
    'File',
    props: {
      'name': ((f) => f.name, (f, a) => f.name = a.str(0)),
      'originalName': ((f) => f.originalName, (f, a) => f.originalName = a.str(0)),
      'size': ((f) => f.size, (f, a) => f.size = a.integer(0)),
      'reader': ((f) => f.reader, (f, a) => f.reader = a.of<filesystem.FileReader>(0)),
    },
    pure: {'asMap': (f, a) => f.asMap()},
  ),
  HostType<filesystem.FileReader>(
    'FileReader',
    pure: {'open': (r, a) => ReaderOf(() => r.open())},
    json: (r) => const <String, Object?>{},
  ),
  HostType<filesystem.Reader>(
    'BlobReader',
    pure: {
      'contentType': (r, a) => r.contentType(),
      'modTime': (r, a) => r.modTime(),
      'size': (r, a) => r.size(),
    },
    methods: {'__read': (r, a) => _read(r.open(), a.integer(0)), 'close': (r, a) => r.close()},
    json: (r) => const <String, Object?>{},
  ),
  HostType<filesystem.Writer>(
    'BlobWriter',
    methods: {
      'write': (w, a) async {
        final Uint8List b = a.bytes(0);
        await w.write(b);
        return b.length;
      },
      'close': (w, a) => w.close(),
    },
    json: (w) => const <String, Object?>{},
  ),
  HostType<filesystem.Attributes>(
    'Attributes',
    props: {
      'cacheControl': ((o) => o.cacheControl, null),
      'contentDisposition': ((o) => o.contentDisposition, null),
      'contentEncoding': ((o) => o.contentEncoding, null),
      'contentLanguage': ((o) => o.contentLanguage, null),
      'contentType': ((o) => o.contentType, null),
      'metadata': ((o) => o.metadata, null),
      'createTime': ((o) => o.createTime, null),
      'modTime': ((o) => o.modTime, null),
      'size': ((o) => o.size, null),
      '~md5': ((o) => o.md5, null),
      'eTag': ((o) => o.etag, null),
    },
  ),
  HostType<filesystem.ListObject>(
    'ListObject',
    props: {
      'key': ((o) => o.key, null),
      'modTime': ((o) => o.modTime, null),
      'size': ((o) => o.size, null),
      '~md5': ((o) => o.md5, null),
      'isDir': ((o) => o.isDir, null),
    },
  ),
  HostType<filesystem.System>(
    'System',
    self: {'setContext': (s, a) => s},
    methods: {
      'close': (s, a) => s.close(),
      'exists': (s, a) => s.exists(a.str(0)),
      'attributes': (s, a) => s.attributes(a.str(0)),
      'getReader': (s, a) => s.getReader(a.str(0)),
      'getFile': (s, a) => s.getFile(a.str(0)),
      'getReuploadableFile': (s, a) => s.getReuploadableFile(a.str(0), a.boolean(1)),
      'copy': (s, a) => s.copy(a.str(0), a.str(1)),
      'list': (s, a) => s.list(a.str(0)),
      'upload': (s, a) => s.upload(a.bytes(0), a.str(1)),
      'uploadFile': (s, a) => s.uploadFile(a.of<filesystem.File>(0), a.str(1)),
      'uploadMultipart': (s, a) => s.uploadMultipart(a.of<RequestFile>(0), a.str(1)),
      'newWriter': (s, a) => s.newWriter(a.str(0)),
      'delete': (s, a) => s.delete(a.str(0)),
      'deletePrefix': (s, a) => s.deletePrefix(a.str(0)),
      'isEmptyDir': (s, a) => s.isEmptyDir(a.str(0)),
      'serve': (s, a) => s.serve(a.of<ResponseWriter>(0), a.of<GoRequest>(1).raw, a.str(2), a.str(3)),
      'createThumb': (s, a) => s.createThumb(a.str(0), a.str(1), a.str(2)),
    },
    json: (s) => const <String, Object?>{},
  ),
  HostType<DirFS>(
    'DirFS',
    methods: {
      'open': (d, a) => _open(p.join(d.dir, a.str(0))),
      'readFile': (d, a) => _readFile(p.join(d.dir, a.str(0))),
      'readDir': (d, a) => _readDir(p.join(d.dir, a.str(0))),
      'stat': (d, a) => GoFileInfo.of(p.join(d.dir, a.str(0))),
    },
    json: (d) => d.dir,
  ),
  HostType<GoFileInfo>(
    'FileInfo',
    pure: {
      'name': (i, a) => i.name,
      'size': (i, a) => i.stat.size,
      'mode': (i, a) => i.mode,
      'type': (i, a) => i.mode & ~0x1FF,
      'modTime': (i, a) => i.stat.modified.toUtc(),
      'isDir': (i, a) => i.isDir,
      'info': (i, a) => i,
      'sys': (i, a) => null,
    },
    json: (i) => const <String, Object?>{},
  ),
  HostType<GoFile>(
    'OSFile',
    methods: {
      '__read': (f, a) => _read(f.read(), a.integer(0)),
      'name': (f, a) => f.path,
      'stat': (f, a) => GoFileInfo.of(f.path),
      'write': (f, a) => f.write(a.bytes(0)),
      'writeString': (f, a) => f.write(utf8.encode(a.str(0))),
      'close': (f, a) => f.close(),
    },
    json: (f) => const <String, Object?>{},
  ),
  HostType<GoRoot>(
    'Root',
    methods: {
      'name': (r, a) => r.dir,
      'close': (r, a) => null,
      'fs': (r, a) => r,
      'open': (r, a) async => _open(await r.path('openat', a.str(0))),
      'create': (r, a) async => _open(await r.path('openat', a.str(0)), flag: _readWrite | _create | _truncate),
      'openFile': (r, a) async => _open(await r.path('openat', a.str(0)), flag: a.integer(1)),
      'openRoot': (r, a) async => GoRoot(await r.path('openat', a.str(0))),
      'mkdir': (r, a) async => _mkdir(await r.path('mkdirat', a.str(0)), a.integer(1)),
      'mkdirAll': (r, a) async => _mkdir(await r.path('mkdirat', a.str(0)), a.integer(1), all: true),
      'chmod': (r, a) async => _chmod(await r.path('chmodat', a.str(0)), a.integer(1)),
      'remove': (r, a) async => _remove(await r.path('unlinkat', a.str(0))),
      'removeAll': (r, a) async => _removeAll(await r.path('unlinkat', a.str(0))),
      'rename': (r, a) async => _rename(await r.path('renameat', a.str(0)), await r.path('renameat', a.str(1))),
      'stat': (r, a) async => GoFileInfo.of(await r.path('statat', a.str(0))),
      'lstat': (r, a) async => GoFileInfo.of(await r.path('lstatat', a.str(0)), link: true),
      'readDir': (r, a) async => _readDir(await r.path('openat', a.str(0))),
      'readFile': (r, a) async => _readFile(await r.path('openat', a.str(0))),
      'writeFile': (r, a) async {
        final Uint8List b = a.bytes(1);
        return _writeFile(await r.path('openat', a.str(0)), b, a.integer(2));
      },
    },
    json: (r) => const <String, Object?>{},
  ),
  HostType<GoCmd>(
    'Cmd',
    props: {
      'path': ((c) => c.path, (c, a) => c.path = a.str(0)),
      'args': ((c) => c.args, (c, a) => c.args = a.strings(0)),
      'env': ((c) => c.env, (c, a) => c.env = a.strings(0)),
      'dir': ((c) => c.dir, (c, a) => c.dir = a.str(0)),
      'stdin': ((c) => null, (c, a) => c.stdin = a[0]),
      'process': ((c) => c.process, null),
      'processState': (
        (c) => c.code == null ? null : {'exitCode': c.code},
        null,
      ),
    },
    pure: {
      'environ': (c, a) => c.env.isNotEmpty ? c.env : [for (final e in environment.entries) '${e.key}=${e.value}'],
      'toString': (c, a) => c.args.join(' '),
      'stdoutPipe': (c, a) => c.pipe(),
      'stderrPipe': (c, a) => c.pipe(err: true),
      'stdinPipe': (c, a) {
        c.stdin = const _Pipe();
        return GoPipe(c);
      },
    },
    methods: {
      'start': (c, a) => c.start(),
      'wait': (c, a) => c.wait(),
      'run': (c, a) => c.run(),
      'output': (c, a) => c.output(),
      'combinedOutput': (c, a) => c.output(both: true),
    },
    json: (c) => const <String, Object?>{},
    text: true,
  ),
  HostType<GoPipe>(
    'StdinPipe',
    methods: {
      'write': (s, a) async {
        final Uint8List b = a.bytes(0);
        s.sink.add(b);
        await s.sink.flush();
        return b.length;
      },
      'close': (s, a) => s.sink.close(),
    },
    json: (s) => const <String, Object?>{},
  ),
  HostType<Process>(
    'Process',
    props: {'pid': ((c) => c.pid, null)},
    methods: {
      'kill': (c, a) => c.kill(ProcessSignal.sigkill) ? null : throw const AppError('os: process already finished'),
    },
    json: (c) => {'Pid': c.pid},
  ),
];

Future<Uint8List> _readFile(String path) => _io('open', path, () => File(path).readAsBytes());

final Map<String, FutureOr<Object?> Function(Args a)> osFunctions = {
  // $filesystem
  r'$filesystem.s3': (a) =>
      filesystem.newS3(a.str(0), a.str(1), a.str(2), a.str(3), a.str(4), a.boolean(5)),
  r'$filesystem.local': (a) => filesystem.newLocal(a.str(0)),
  r'$filesystem.fileFromPath': (a) =>
      _io('stat', a.str(0), () => filesystem.newFileFromPath(a.str(0))),
  r'$filesystem.fileFromBytes': (a) => filesystem.newFileFromBytes(a.bytes(0), a.str(1)),
  r'$filesystem.fileFromMultipart': (a) => fileOf(a[0]),
  r'$filesystem.fileFromURL': (a) => filesystem.newFileFromURL(
    a.str(0),
    timeout: Duration(seconds: a.integer(1) == 0 ? 120 : a.integer(1)),
  ),

  // $filepath
  r'$filepath.base': (a) => _base(a.str(0)),
  r'$filepath.clean': (a) => _clean(a.str(0)),
  r'$filepath.dir': (a) => _clean(a.str(0).substring(0, a.str(0).lastIndexOf(_sep) + 1)),
  r'$filepath.ext': (a) => _ext(a.str(0)),
  r'$filepath.fromSlash': (a) => a.str(0).replaceAll('/', _sep),
  r'$filepath.toSlash': (a) => a.str(0).replaceAll(_sep, '/'),
  r'$filepath.isAbs': (a) => p.isAbsolute(a.str(0)),
  r'$filepath.join': (a) {
    final List<String> parts = a.restStrings(0).where((s) => s != '').toList();
    return parts.isEmpty ? '' : _clean(parts.join(_sep));
  },
  r'$filepath.match': (a) => _glob(a.str(0)).hasMatch(a.str(1)),
  r'$filepath.rel': (a) {
    if (p.isAbsolute(a.str(0)) != p.isAbsolute(a.str(1))) {
      throw AppError("Rel: can't make ${a.str(1)} relative to ${a.str(0)}");
    }
    return p.relative(a.str(1), from: a.str(0));
  },
  r'$filepath.split': (a) {
    final int i = a.str(0).lastIndexOf(_sep) + 1;
    return [a.str(0).substring(0, i), a.str(0).substring(i)];
  },
  r'$filepath.splitList': (a) => a.str(0) == '' ? const <String>[] : a.str(0).split(Platform.isWindows ? ';' : ':'),
  r'$filepath.glob': (a) => _globFiles(a.str(0)),
  r'$filepath.walk': (a) => _walk(a.str(0), a.of<JsFunction>(1)),
  r'$filepath.walkDir': (a) => _walk(a.str(0), a.of<JsFunction>(1)),

  // $os
  r'$os.exec': (a) => GoCmd(a.str(0), a.restStrings(1)),
  r'$os.cmd': (a) => GoCmd(a.str(0), a.restStrings(1)),
  r'$os.exit': (a) => exit(a.integer(0)),
  r'$os.getenv': (a) => getenv(a.str(0)),
  r'$os.dirFS': (a) => DirFS(a.str(0)),
  r'$os.stat': (a) => GoFileInfo.of(a.str(0)),
  r'$os.readFile': (a) => _readFile(a.str(0)),
  r'$os.writeFile': (a) => _writeFile(a.str(0), a.bytes(1), a.integer(2)),
  r'$os.readDir': (a) => _readDir(a.str(0)),
  r'$os.tempDir': (a) {
    final String dir = getenv(Platform.isWindows ? 'TEMP' : 'TMPDIR');
    return dir != '' ? dir : (Platform.isWindows ? Directory.systemTemp.path : '/tmp');
  },
  r'$os.truncate': (a) => _io<void>('truncate', a.str(0), () async {
    if (!await File(a.str(0)).exists()) throw _notFound(a.str(0));
    final RandomAccessFile f = await File(a.str(0)).open(mode: FileMode.append);
    try {
      await f.truncate(a.integer(1));
    } finally {
      await f.close();
    }
  }),
  r'$os.getwd': (a) => Directory.current.path,
  r'$os.mkdir': (a) => _mkdir(a.str(0), a.integer(1)),
  r'$os.mkdirAll': (a) => _mkdir(a.str(0), a.integer(1), all: true),
  r'$os.rename': (a) => _rename(a.str(0), a.str(1)),
  r'$os.remove': (a) => _remove(a.str(0)),
  r'$os.removeAll': (a) => _removeAll(a.str(0)),
  r'$os.openRoot': (a) async {
    if (!(await GoFileInfo.of(a.str(0))).isDir) throw AppError('open ${a.str(0)}: not a directory');
    return GoRoot(a.str(0));
  },
  r'$os.openInRoot': (a) async => _open(await GoRoot(a.str(0)).path('openat', a.str(1))),

  // $http
  r'$http.send': (a) => _send(a.map(0)),
};
