// Dart only: keeps the compiled Go (RE2) patterns, which users write in fields.
import '../tools/go_regexp.dart';
import '../tools/lru_cache.dart';

final LruCache<String, bool Function(String)> _cache = LruCache<String, bool Function(String)>(256);

/// Whether [value] has a match of [pattern]. A wrong pattern never matches.
bool matchesRegex(String pattern, String value) {
  bool Function(String)? matcher = _cache.get(pattern);
  if (matcher == null) {
    try {
      matcher = compileMatcher(pattern);
    } on RegExpSyntaxException {
      return false;
    }
    _cache.set(pattern, matcher);
  }
  return matcher(value);
}
