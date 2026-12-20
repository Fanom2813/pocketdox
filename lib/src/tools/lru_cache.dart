// Dart only: a small cache with a fixed size. The Go caches stop to take new
// entries when they are full, this one drops the entry that was not used for
// the longest time.

/// A map that keeps the last [max] used entries. It is for one isolate.
final class LruCache<K, V extends Object> {
  LruCache(this.max);

  final int max;
  final Map<K, V> _entries = <K, V>{};

  int get length => _entries.length;

  V? get(K key) {
    final V? v = _entries.remove(key);
    if (v != null) _entries[key] = v; // move it to the end
    return v;
  }

  void set(K key, V value) {
    _entries.remove(key);
    if (_entries.length >= max) _entries.remove(_entries.keys.first);
    _entries[key] = value;
  }
}
