// Dart only: keeps the compiled Go (RE2) patterns, which users write in fields.
import '../tools/go_regexp.dart';
import '../tools/lru_cache.dart';

export '../tools/go_regexp.dart' show RegExpSyntaxException;

final LruCache<String, RegExp> _cache = LruCache<String, RegExp>(256);

/// Compiles [pattern], with a small cache. Throws a [RegExpSyntaxException] when it is not valid.
RegExp compileRegex(String pattern) {
  final RegExp? hit = _cache.get(pattern);
  if (hit != null) return hit;
  final RegExp re = compileRegExp(pattern);
  _cache.set(pattern, re);
  return re;
}
