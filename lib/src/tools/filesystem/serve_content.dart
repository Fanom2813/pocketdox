// No upstream file: Go's http.ServeContent (net/http/fs.go). Dox's own file responses
// have no If-Match, If-Range and multipart ranges, and force some types to a download.
// Copyright 2009 The Go Authors. BSD licence.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show DoxRequest;
import 'package:path/path.dart' as p;

import '../router/response.dart';
import '../security/random.dart';
import 'sniff.dart';

/// Opens the bytes from start (inclusive) to end (exclusive, or to the end).
typedef OpenRange = Stream<List<int>> Function(int start, int? end);

/// Whether the answer to [req] can be something else than the whole content.
bool isPartialRequest(DoxRequest req) =>
    req.method == 'HEAD' ||
    req.httpHeaders.value('range') != null ||
    req.httpHeaders.value('if-none-match') != null ||
    req.httpHeaders.value('if-modified-since') != null ||
    req.httpHeaders.value('if-match') != null ||
    req.httpHeaders.value('if-unmodified-since') != null;

/// ServeContent replies to the request using the content of [open]. The main benefit of
/// ServeContent is that it handles Range requests properly, sets the MIME type, and
/// handles If-Match, If-Unmodified-Since, If-None-Match, If-Modified-Since,
/// and If-Range requests.
///
/// If the response's Content-Type header is not set, ServeContent
/// first tries to deduce the type from name's file extension and,
/// if that fails, falls back to reading the first block of the content.
/// The name is otherwise unused.
///
/// If modtime is not null or the Unix epoch, ServeContent
/// includes it in a Last-Modified header in the response.
///
/// If the caller has set w's ETag header formatted per RFC 7232, section 2.3,
/// ServeContent uses it to handle requests using If-Match, If-None-Match, or If-Range.
FutureOr<void> serveContent(
  ResponseWriter w,
  DoxRequest req,
  String name,
  DateTime? modTime,
  int size,
  OpenRange open,
) {
  final DateTime? mod = modTime == null || modTime.year <= 1 || modTime.millisecondsSinceEpoch == 0
      ? null
      : modTime.toUtc();
  final ResponseHeader h = w.header();
  if (mod != null) h.set('Last-Modified', HttpDate.format(mod));

  final (bool done, String rangeHeader) = _checkPreconditions(w, req, mod);
  if (done) return null;

  if (h.get('Content-Type') == '') {
    final String type = typeByExtension(p.extension(name));
    if (type == '') return _sniff(w, req, size, open, rangeHeader);
    h.set('Content-Type', type);
  }
  _send(w, req, size, open, rangeHeader);
}

Future<void> _sniff(ResponseWriter w, DoxRequest req, int size, OpenRange open, String rangeHeader) async {
  final BytesBuilder head = BytesBuilder(copy: false);
  await open(0, sniffLen).forEach(head.add);
  w.header().set('Content-Type', detectContentType(head.takeBytes()));
  _send(w, req, size, open, rangeHeader);
}

void _send(ResponseWriter w, DoxRequest req, int size, OpenRange open, String rangeHeader) {
  final ResponseHeader h = w.header();
  List<_Range> ranges;
  try {
    ranges = _parseRange(rangeHeader, size);
  } on FormatException catch (e) {
    if (e.message == _noOverlap) {
      if (size > 0) h.set('Content-Range', 'bytes */$size');
      if (size == 0) return _sendAll(w, req, size, open);
    }
    return _serveError(w, e.message, 416);
  }
  // The total number of bytes in all the ranges is larger than the size of the file by
  // itself, so this is probably an attack, or a dumb client. Ignore the range request.
  final int sum = ranges.fold(0, (int n, _Range r) => n + r.length);
  if (ranges.isEmpty || sum > size) return _sendAll(w, req, size, open);

  h.set('Accept-Ranges', 'bytes');
  if (ranges.length == 1) {
    // RFC 7233, Section 4.1:
    // "If a single part is being transferred, the server
    // generating the 206 response MUST generate a Content-Range
    // header field, describing what range of the selected
    // representation is enclosed, and a payload consisting of the
    // range.
    // ...
    // A server MUST NOT generate a multipart response to a
    // request for a single range, since a client that does not
    // request multiple parts might not support multipart
    // responses."
    final _Range r = ranges.first;
    h
      ..set('Content-Range', r.contentRange(size))
      ..set('Content-Length', '${r.length}');
    return w.send(206, req.method == 'HEAD' ? null : open(r.start, r.start + r.length));
  }

  final String boundary = randomString(60);
  final String type = h.get('Content-Type');
  final List<Uint8List> heads = <Uint8List>[
    for (int i = 0; i < ranges.length; i++)
      utf8.encode(
        '${i == 0 ? '' : '\r\n'}--$boundary\r\n'
        'Content-Range: ${ranges[i].contentRange(size)}\r\nContent-Type: $type\r\n\r\n',
      ),
  ];
  final Uint8List tail = utf8.encode('\r\n--$boundary--\r\n');
  h
    ..set('Content-Type', 'multipart/byteranges; boundary=$boundary')
    ..set('Content-Length', '${heads.fold(sum + tail.length, (int n, Uint8List b) => n + b.length)}');
  Stream<List<int>> body() async* {
    for (int i = 0; i < ranges.length; i++) {
      yield heads[i];
      yield* open(ranges[i].start, ranges[i].start + ranges[i].length);
    }
    yield tail;
  }

  w.send(206, req.method == 'HEAD' ? null : body());
}

void _sendAll(ResponseWriter w, DoxRequest req, int size, OpenRange open) {
  final ResponseHeader h = w.header()..set('Accept-Ranges', 'bytes');
  if (h.get('Content-Encoding') == '') h.set('Content-Length', '$size');
  w.send(200, req.method == 'HEAD' ? null : open(0, null));
}

/// Error replies to the request with the specified error message and HTTP code.
void _serveError(ResponseWriter w, String text, int code) {
  w.header()
    ..del('Cache-Control')
    ..del('Content-Encoding')
    ..del('Etag')
    ..del('Last-Modified')
    ..del('Content-Length')
    ..set('Content-Type', 'text/plain; charset=utf-8')
    ..set('X-Content-Type-Options', 'nosniff');
  w.send(code, '$text\n');
}

// -------------------------------------------------------------------

/// scanETag determines if a syntactically valid ETag is present at s. If so,
/// the ETag and remaining text after consuming ETag is returned. Otherwise,
/// it returns "", "".
(String, String) _scanETag(String s) {
  final Match? m = _etag.matchAsPrefix(s.trim());
  return m == null ? ('', '') : (m[0]!, s.trim().substring(m.end));
}

final RegExp _etag = RegExp('(?:W/)?"[\x21\x23-\x7E\x80-\xFF]*"');

/// etagStrongMatch reports whether a and b match using strong ETag comparison.
bool _strongMatch(String a, String b) => a == b && a.startsWith('"');

/// etagWeakMatch reports whether a and b match using weak ETag comparison.
bool _weakMatch(String a, String b) => _unweak(a) == _unweak(b);

String _unweak(String s) => s.startsWith('W/') ? s.substring(2) : s;

/// Whether one ETag of the [header] list matches, or the list is "*".
bool _matchesAny(String header, String etag, bool Function(String a, String b) match) {
  String rest = header.trim();
  while (rest != '') {
    if (rest.startsWith(',')) {
      rest = rest.substring(1).trim();
      continue;
    }
    if (rest.startsWith('*')) return true;
    final (String tag, String remain) = _scanETag(rest);
    if (tag == '') return false;
    if (match(tag, etag)) return true;
    rest = remain.trim();
  }
  return false;
}

DateTime? _parseTime(String? s) {
  if (s == null || s == '') return null;
  try {
    return HttpDate.parse(s);
  } on HttpException {
    return null;
  }
}

/// The Last-Modified header truncates sub-second precision so the modtime needs to be
/// truncated too.
int _seconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// checkPreconditions evaluates request preconditions and reports whether a precondition
/// resulted in sending StatusNotModified or StatusPreconditionFailed.
(bool, String) _checkPreconditions(ResponseWriter w, DoxRequest req, DateTime? mod) {
  String header(String name) => req.httpHeaders.value(name) ?? '';
  final bool isGet = req.method == 'GET' || req.method == 'HEAD';
  final String etag = w.header().get('Etag');

  // This function carefully follows RFC 7232 section 6.
  final String ifMatch = header('if-match');
  bool failed = false;
  if (ifMatch != '') {
    failed = !_matchesAny(ifMatch, etag, _strongMatch);
  } else if (mod != null) {
    final DateTime? since = _parseTime(header('if-unmodified-since'));
    failed = since != null && _seconds(mod) > _seconds(since);
  }
  if (failed) {
    w.send(412, null);
    return (true, '');
  }

  final String ifNoneMatch = header('if-none-match');
  if (ifNoneMatch != '') {
    if (_matchesAny(ifNoneMatch, etag, _weakMatch)) {
      isGet ? _writeNotModified(w) : w.send(412, null);
      return (true, '');
    }
  } else if (isGet && mod != null) {
    final DateTime? since = _parseTime(header('if-modified-since'));
    if (since != null && _seconds(mod) <= _seconds(since)) {
      _writeNotModified(w);
      return (true, '');
    }
  }

  final String range = header('range');
  return (false, range != '' && isGet && !_ifRange(header('if-range'), etag, mod) ? '' : range);
}

bool _ifRange(String value, String etag, DateTime? mod) {
  if (value == '') return true;
  final (String tag, _) = _scanETag(value);
  if (tag != '') return _strongMatch(tag, etag);
  // The If-Range value is typically the ETag value, but it may also be
  // the modtime date. See golang.org/issue/8367.
  final DateTime? t = _parseTime(value);
  return mod != null && t != null && _seconds(t) == _seconds(mod);
}

void _writeNotModified(ResponseWriter w) {
  // RFC 7232 section 4.1:
  // a sender SHOULD NOT generate representation metadata other than the
  // above listed fields unless said metadata exists for the purpose of
  // guiding cache updates (e.g., Last-Modified might be useful if the
  // response does not have an ETag field).
  final ResponseHeader h = w.header()
    ..del('Content-Type')
    ..del('Content-Length')
    ..del('Content-Encoding');
  if (h.get('Etag') != '') h.del('Last-Modified');
  w.send(304, null);
}

/// httpRange specifies the byte range to be sent to the client.
class _Range {
  _Range(this.start, this.length);
  final int start;
  final int length;

  String contentRange(int size) => 'bytes $start-${start + length - 1}/$size';
}

const String _noOverlap = 'invalid range: failed to overlap';

/// parseRange parses a Range header string as per RFC 7233.
List<_Range> _parseRange(String s, int size) {
  if (s == '') return const <_Range>[]; // header not present
  const FormatException invalid = FormatException('invalid range');
  const String prefix = 'bytes=';
  if (!s.startsWith(prefix)) throw invalid;
  final List<_Range> ranges = <_Range>[];
  bool noOverlap = false;
  for (final String part in s.substring(prefix.length).split(',')) {
    final String ra = part.trim();
    if (ra == '') continue;
    final RegExpMatch m = _rangeSpec.firstMatch(ra) ?? (throw invalid);
    final int? start = m[1] == '' ? null : int.tryParse(m[1]!) ?? (throw invalid);
    int? end = m[2] == '' ? null : int.tryParse(m[2]!) ?? (throw invalid);
    if (start == null) {
      // If no start is specified, end specifies the
      // range start relative to the end of the file.
      if (end == null) throw invalid;
      if (end > size) end = size;
      ranges.add(_Range(size - end, end));
      continue;
    }
    if (start >= size) {
      // If the range begins after the size of the content,
      // then it does not overlap.
      noOverlap = true;
      continue;
    }
    if (end != null && start > end) throw invalid;
    // If no end is specified, range extends to end of the file.
    if (end == null || end >= size) end = size - 1;
    ranges.add(_Range(start, end - start + 1));
  }
  // The specified ranges did not overlap with the content.
  if (noOverlap && ranges.isEmpty) throw const FormatException(_noOverlap);
  return ranges;
}

final RegExp _rangeSpec = RegExp(r'^\+?(\d*)\s*-\s*\+?(\d*)$');
