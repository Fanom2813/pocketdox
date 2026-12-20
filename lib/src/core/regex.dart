// Dart only: keeps the compiled Go (RE2) patterns, which users write in fields.
import 'dart:collection';

import '../tools/go_regexp.dart';

export '../tools/go_regexp.dart' show RegExpSyntaxException;

final LinkedHashMap<String, RegExp> _cache = LinkedHashMap<String, RegExp>();

/// Compiles [pattern], with a small cache. Throws a [RegExpSyntaxException] when it is not valid.
RegExp compileRegex(String pattern) {
  final RegExp? hit = _cache.remove(pattern);
  if (hit != null) return _cache[pattern] = hit;
  final RegExp re = compileRegExp(pattern);
  if (_cache.length >= 256) _cache.remove(_cache.keys.first);
  return _cache[pattern] = re;
}
