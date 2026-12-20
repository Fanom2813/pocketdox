// Dart only: port of the quoting of dbx db.go and builder_sqlite.go.

/// Quotes a string for being embedded in a SQL statement.
String quote(String s) => "'${s.replaceAll("'", "''")}'";

/// Quotes a table name without a schema prefix.
String quoteSimpleTableName(String s) => s.contains('`') ? s : '`$s`';

/// Quotes a column name without a table prefix.
String quoteSimpleColumnName(String s) =>
    s == '*' || s.contains('`') ? s : '`$s`';

/// Quotes a table name. A name with "(" or "{{" is returned as it is.
String quoteTableName(String s) {
  if (s.contains('(') || s.contains('{{')) return s;
  if (!s.contains('.')) return quoteSimpleTableName(s);
  return s.split('.').map(quoteSimpleTableName).join('.');
}

/// Quotes a column name. A name with "(", "{{" or "[[" is returned as it is.
String quoteColumnName(String s) {
  if (s.contains('(') || s.contains('{{') || s.contains('[[')) return s;
  final int dot = s.lastIndexOf('.');
  if (dot < 0) return quoteSimpleColumnName(s);
  return '${quoteTableName(s.substring(0, dot))}.'
      '${quoteSimpleColumnName(s.substring(dot + 1))}';
}

bool _isWord(int c) =>
    c >= 0x61 && c <= 0x7A ||
    c >= 0x41 && c <= 0x5A ||
    c >= 0x30 && c <= 0x39 ||
    c == 0x5F;

bool _isSpace(int c) => c == 0x20 || c >= 0x09 && c <= 0x0D && c != 0x0B;

/// Replaces the `{:name}` params with `?`, and quotes the `{{table}}` and
/// `[[column]]` names. The names of the params are added to [names] in order.
String processSQL(String s, List<String> names) {
  StringBuffer? out;
  int copied = 0;
  final int n = s.length;
  for (int i = 0; i < n - 1; i++) {
    final int c = s.codeUnitAt(i);
    if (c != 0x7B && c != 0x5B) continue;
    final int next = s.codeUnitAt(i + 1);
    int j = i + 2;
    if (c == 0x7B && next == 0x3A) {
      while (j < n && _isWord(s.codeUnitAt(j))) {
        j++;
      }
      if (j == i + 2 || j >= n || s.codeUnitAt(j) != 0x7D) continue;
      names.add(s.substring(i + 2, j));
      (out ??= StringBuffer())
        ..write(s.substring(copied, i))
        ..write('?');
      copied = j + 1;
      i = j;
    } else if (next == c) {
      while (j < n) {
        final int d = s.codeUnitAt(j);
        if (!_isWord(d) && d != 0x2D && d != 0x2E && d != 0x20) break;
        j++;
      }
      final int close = c + 2; // } or ]
      if (j == i + 2 ||
          j + 1 >= n ||
          s.codeUnitAt(j) != close ||
          s.codeUnitAt(j + 1) != close) {
        continue;
      }
      final String name = s.substring(i + 2, j);
      (out ??= StringBuffer())
        ..write(s.substring(copied, i))
        ..write(c == 0x7B ? quoteTableName(name) : quoteColumnName(name));
      copied = j + 2;
      i = j + 1;
    }
  }
  if (out == null) return s;
  out.write(s.substring(copied));
  return out.toString();
}

/// Splits "name AS alias" or "name alias". The alias is null when there is none.
(String, String?) splitAlias(String s) {
  int i = s.length;
  while (i > 0) {
    final int c = s.codeUnitAt(i - 1);
    if (!_isWord(c) && c != 0x2D && c != 0x2E) break;
    i--;
  }
  if (i == s.length || i == 0) return (s, null);
  int j = i;
  while (j > 0 && _isSpace(s.codeUnitAt(j - 1))) {
    j--;
  }
  if (j == i) return (s, null);
  final String alias = s.substring(i);
  if (j >= 3 &&
      s.codeUnitAt(j - 1) | 0x20 == 0x73 &&
      s.codeUnitAt(j - 2) | 0x20 == 0x61 &&
      _isSpace(s.codeUnitAt(j - 3))) {
    j -= 3;
    while (j > 0 && _isSpace(s.codeUnitAt(j - 1))) {
      j--;
    }
  }
  return (s.substring(0, j), alias);
}

/// Splits "name ASC" or "name DESC". The direction is null when there is none.
(String, String?) splitDirection(String s) {
  int i = s.length;
  while (i > 0 && _isWord(s.codeUnitAt(i - 1))) {
    i--;
  }
  final int length = s.length - i;
  if (i == 0 || length != 3 && length != 4 || !_isSpace(s.codeUnitAt(i - 1))) {
    return (s, null);
  }
  final String direction = s.substring(i);
  final String upper = direction.toUpperCase();
  if (upper != 'ASC' && upper != 'DESC') return (s, null);
  while (i > 0 && _isSpace(s.codeUnitAt(i - 1))) {
    i--;
  }
  return (s.substring(0, i), direction);
}
