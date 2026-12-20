// Ported from: tools/inflector/singularize.go

// note: the patterns are extracted from popular Ruby/PHP/Node.js inflector packages
const List<(String, String)> _singularRules = <(String, String)>[
  (r'([nrlm]ese|deer|fish|sheep|measles|ois|pox|media|ss)$', r'${1}'),
  (r'^(sea[- ]bass)$', r'${1}'),
  (r'(s)tatuses$', r'${1}tatus'),
  (r'(f)eet$', r'${1}oot'),
  (r'(t)eeth$', r'${1}ooth'),
  (r'^(.*)(menu)s$', r'${1}${2}'),
  (r'(quiz)zes$', r'${1}'),
  (r'(matr)ices$', r'${1}ix'),
  (r'(vert|ind)ices$', r'${1}ex'),
  (r'^(ox)en', r'${1}'),
  (r'(alias)es$', r'${1}'),
  (r'(alumn|bacill|cact|foc|fung|nucle|radi|stimul|syllab|termin|viri?)i$', r'${1}us'),
  (r'([ftw]ax)es', r'${1}'),
  (r'(cris|ax|test)es$', r'${1}is'),
  (r'(shoe)s$', r'${1}'),
  (r'(o)es$', r'${1}'),
  (r'ouses$', r'ouse'),
  (r'([^a])uses$', r'${1}us'),
  (r'([m|l])ice$', r'${1}ouse'),
  (r'(x|ch|ss|sh)es$', r'${1}'),
  (r'(m)ovies$', r'${1}ovie'),
  (r'(s)eries$', r'${1}eries'),
  (r'([^aeiouy]|qu)ies$', r'${1}y'),
  (r'([lr])ves$', r'${1}f'),
  (r'(tive)s$', r'${1}'),
  (r'(hive)s$', r'${1}'),
  (r'(drive)s$', r'${1}'),
  (r'([^fo])ves$', r'${1}fe'),
  (r'(^analy)ses$', r'${1}sis'),
  (r'(analy|diagno|^ba|(p)arenthe|(p)rogno|(s)ynop|(t)he)ses$', r'${1}${2}sis'),
  (r'([ti])a$', r'${1}um'),
  (r'(p)eople$', r'${1}erson'),
  (r'(m)en$', r'${1}an'),
  (r'(c)hildren$', r'${1}hild'),
  (r'(n)ews$', r'${1}ews'),
  (r'(n)etherlands$', r'${1}etherlands'),
  (r'eaus$', r'eau'),
  (r'(currenc)ies$', r'${1}y'),
  (r'^(.*us)$', r'${1}'),
  (r's$', r''),
];

/// Compiled on first use.
final List<RegExp?> _compiled = List<RegExp?>.filled(
  _singularRules.length,
  null,
);

final RegExp _group = RegExp(r'\$\{(\d)\}');

/// Converts the specified word into its singular version.
///
/// For example: `singularize("people")` is "person".
String singularize(String word) {
  if (word.isEmpty) return '';
  for (int i = 0; i < _singularRules.length; i++) {
    final (String pattern, String replacement) = _singularRules[i];
    final RegExp re = _compiled[i] ??= RegExp(pattern, caseSensitive: false);
    if (!re.hasMatch(word)) continue;
    return word.replaceAllMapped(
      re,
      (Match m) => replacement.replaceAllMapped(
        _group,
        (Match g) => m[int.parse(g[1]!)] ?? '',
      ),
    );
  }
  return word;
}
