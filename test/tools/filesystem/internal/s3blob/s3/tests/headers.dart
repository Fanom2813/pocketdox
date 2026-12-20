// Ported from: tools/filesystem/internal/s3blob/s3/tests/headers.go
import 'package:pocketdox/src/tools/http_client.dart';

/// ExpectHeaders checks whether specified headers match the expectations.
/// The expectations map entry key is the header name (case insensitive).
/// The expectations map entry value is the first header value. If wrapped with `^...$`
/// it is compared as regular expression.
bool expectHeaders(Map<String, String> headers, Map<String, String> expectations) {
  final Map<String, String> lower = <String, String>{
    for (final MapEntry<String, String> e in headers.entries) e.key.toLowerCase(): e.value,
  };

  for (final MapEntry<String, String> e in expectations.entries) {
    final String v = lower[e.key.toLowerCase()] ?? '';

    String pattern = e.value;
    if (!pattern.startsWith('^') && !pattern.endsWith(r'$')) {
      pattern = '^${RegExp.escape(pattern)}\$';
    }

    if (!RegExp(pattern).hasMatch(v)) return false;
  }

  return true;
}

/// expectRequestHeaders is the same as [expectHeaders] for the headers of a [Request].
bool expectRequestHeaders(Request req, Map<String, String> expectations) =>
    expectHeaders(req.headers, expectations);
