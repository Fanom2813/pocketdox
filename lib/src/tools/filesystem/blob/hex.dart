// Ported from: tools/filesystem/blob/hex.go

/// HexEscape returns s, with all runes for which shouldEscape returns true
/// escaped to "__0xXXX__", where XXX is the hex representation of the rune
/// value. For example, " " would escape to "__0x20__".
///
/// Non-UTF-8 strings will have their non-UTF-8 characters escaped to
/// unicode.ReplacementChar; the original value is lost. Please file an
/// issue if you need non-UTF8 support.
///
/// Note: shouldEscape takes the whole string as a slice of runes and an
/// index. Passing it a single byte or a single rune doesn't provide
/// enough context for some escape decisions; for example, the caller might
/// want to escape the second "/" in "//" but not the first one.
/// We pass a slice of runes instead of the string or a slice of bytes
/// because some decisions will be made on a rune basis (e.g., encode
/// all non-ASCII runes).
String hexEscape(String s, bool Function(List<int> runes, int i) shouldEscape) {
  final List<int> runes = s.runes.toList(growable: false);
  StringBuffer? out;
  for (int i = 0; i < runes.length; i++) {
    if (shouldEscape(runes, i)) {
      out ??= StringBuffer(String.fromCharCodes(runes, 0, i));
      out.write('__0x${runes[i].toRadixString(16)}__');
    } else {
      out?.writeCharCode(runes[i]);
    }
  }
  return out?.toString() ?? s;
}

final RegExp _escaped = RegExp('__0x([+-]?[0-9a-fA-F]+)__');

/// HexUnescape reverses HexEscape.
String hexUnescape(String s) => !s.contains('__0x')
    ? s
    : s.replaceAllMapped(_escaped, (Match m) {
        final int? c = int.tryParse(m[1]!, radix: 16);
        if (c == null || c > 0x7FFFFFFF || c < -0x80000000) return m[0]!;
        return String.fromCharCode(c < 0 || c > 0x10FFFF ? 0xFFFD : c);
      });
