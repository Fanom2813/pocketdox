// Not a port of an upstream file: a tiny stand-in for Go's fmt.Sprintf, only used to build the names of the
// generated sub-tests (so the %v / %#v / %q verbs are approximations, not exact Go formatting).
String sprintf_(String format, [Object? a1, Object? a2, Object? a3, Object? a4, Object? a5, Object? a6]) {
  final List<Object?> args = <Object?>[a1, a2, a3, a4, a5, a6];
  int i = 0;
  return format.replaceAllMapped(RegExp(r'%[-+# 0-9.]*[a-zA-Z]'), (Match m) {
    if (i >= args.length) return m.group(0)!;
    final Object? a = args[i++];
    final String verb = m.group(0)!;
    if (verb.endsWith('q')) return '"$a"';
    if (verb == '%#v') return a is String ? '"$a"' : '$a';
    return '$a';
  });
}
