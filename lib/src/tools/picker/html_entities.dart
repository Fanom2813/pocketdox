// Dart only: the named HTML entities, for the excerpt modifier.
//
// Only the entities of HTML 4 are known here. HTML 5 has about 2000 more, which
// are kept as they are written.

/// The names of the characters 160 to 255, in order.
const String _latin1 =
    'nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not '
    'shy reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 '
    'ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde '
    'Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc '
    'Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave '
    'Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml '
    'aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml '
    'eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave '
    'uacute ucirc uuml yacute thorn yuml';

/// The other names with their character code (in base 16).
const String _symbols =
    'OElig:152 oelig:153 Scaron:160 scaron:161 Yuml:178 fnof:192 circ:2c6 '
    'tilde:2dc Alpha:391 Beta:392 Gamma:393 Delta:394 Epsilon:395 Zeta:396 '
    'Eta:397 Theta:398 Iota:399 Kappa:39a Lambda:39b Mu:39c Nu:39d Xi:39e '
    'Omicron:39f Pi:3a0 Rho:3a1 Sigma:3a3 Tau:3a4 Upsilon:3a5 Phi:3a6 '
    'Chi:3a7 Psi:3a8 Omega:3a9 alpha:3b1 beta:3b2 gamma:3b3 delta:3b4 '
    'epsilon:3b5 zeta:3b6 eta:3b7 theta:3b8 iota:3b9 kappa:3ba lambda:3bb '
    'mu:3bc nu:3bd xi:3be omicron:3bf pi:3c0 rho:3c1 sigmaf:3c2 sigma:3c3 '
    'tau:3c4 upsilon:3c5 phi:3c6 chi:3c7 psi:3c8 omega:3c9 thetasym:3d1 '
    'upsih:3d2 piv:3d6 ensp:2002 emsp:2003 thinsp:2009 zwnj:200c zwj:200d '
    'lrm:200e rlm:200f ndash:2013 mdash:2014 lsquo:2018 rsquo:2019 '
    'sbquo:201a ldquo:201c rdquo:201d bdquo:201e dagger:2020 Dagger:2021 '
    'bull:2022 hellip:2026 permil:2030 prime:2032 Prime:2033 lsaquo:2039 '
    'rsaquo:203a oline:203e frasl:2044 euro:20ac image:2111 weierp:2118 '
    'real:211c trade:2122 alefsym:2135 larr:2190 uarr:2191 rarr:2192 '
    'darr:2193 harr:2194 crarr:21b5 lArr:21d0 uArr:21d1 rArr:21d2 '
    'dArr:21d3 hArr:21d4 forall:2200 part:2202 exist:2203 empty:2205 '
    'nabla:2207 isin:2208 notin:2209 ni:220b prod:220f sum:2211 minus:2212 '
    'lowast:2217 radic:221a prop:221d infin:221e ang:2220 and:2227 or:2228 '
    'cap:2229 cup:222a int:222b there4:2234 sim:223c cong:2245 asymp:2248 '
    'ne:2260 equiv:2261 le:2264 ge:2265 sub:2282 sup:2283 nsub:2284 '
    'sube:2286 supe:2287 oplus:2295 otimes:2297 perp:22a5 sdot:22c5 '
    'lceil:2308 rceil:2309 lfloor:230a rfloor:230b lang:2329 rang:232a '
    'loz:25ca spades:2660 clubs:2663 hearts:2665 diams:2666';

final Map<String, int> _entities = <String, int>{
  'amp': 0x26,
  'lt': 0x3C,
  'gt': 0x3E,
  'quot': 0x22,
  'AMP': 0x26,
  'LT': 0x3C,
  'GT': 0x3E,
  'QUOT': 0x22,
  'apos': 0x27,
  for (final (int i, String name) in _latin1.split(' ').indexed)
    name: 160 + i,
  for (final String s in _symbols.split(' '))
    s.substring(0, s.indexOf(':')): int.parse(
      s.substring(s.indexOf(':') + 1),
      radix: 16,
    ),
};

/// Whether the name is also valid without the semicolon.
bool _isLegacy(String name, int code) => code < 256 && name != 'apos';

/// The characters that 128 to 159 stand for in a numeric entity.
const List<int> _windows1252 = <int>[
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F, //
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
];

final RegExp _entity = RegExp(
  r'&(?:#[xX]([0-9a-fA-F]+);?|#([0-9]+);?|([a-zA-Z][a-zA-Z0-9]*)(;?))',
);

/// Replaces the entities in an HTML text.
String decodeHtmlEntities(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(_entity, (Match m) {
    final String? digits = m[1] ?? m[2];
    if (digits != null) {
      final int code = digits.length > 8
          ? 0xFFFD
          : int.parse(digits, radix: m[1] != null ? 16 : 10);
      if (code >= 0x80 && code <= 0x9F) {
        return String.fromCharCode(_windows1252[code - 0x80]);
      }
      return code == 0 || code > 0x10FFFF || code >= 0xD800 && code <= 0xDFFF
          ? '\uFFFD'
          : String.fromCharCode(code);
    }
    final String name = m[3]!;
    final int? code = _entities[name];
    if (code != null && (m[4] == ';' || _isLegacy(name, code))) {
      return String.fromCharCode(code);
    }
    // the longest start of the name that is valid without the semicolon
    for (int i = name.length < 6 ? name.length - 1 : 6; i > 1; i--) {
      final String start = name.substring(0, i);
      final int? c = _entities[start];
      if (c != null && _isLegacy(start, c)) {
        return '${String.fromCharCode(c)}${m[0]!.substring(i + 1)}';
      }
    }
    return m[0]!;
  });
}
