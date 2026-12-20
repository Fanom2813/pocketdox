// Ported from: tools/dbutils/index.go

import '../tokenizer/tokenizer.dart';

final RegExp _indexRegex = RegExp(
  r'\s*create\s+(unique\s+)?\s*index\s*(if\s+not\s+exists\s+)?(\S*)\s+on\s+(\S*)\s*\(([\s\S]*?)\)(?:\s+where\s+([\s\S]*?))?\s*$',
  caseSensitive: false,
);
final RegExp _indexColumnRegex = RegExp(
  r'^([\s\S]+?)(?:\s+collate\s+([\w]+))?(?:\s+(asc|desc))?\s*$',
  caseSensitive: false,
);

/// A single parsed SQL index column.
final class IndexColumn {
  IndexColumn({this.name = '', this.collate = '', this.sort = ''});

  /// identifier or expression
  String name;
  String collate;
  String sort;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'collate': collate,
    'sort': sort,
  };
}

/// A single parsed SQL CREATE INDEX expression.
final class Index {
  Index({
    this.schemaName = '',
    this.indexName = '',
    this.tableName = '',
    this.where = '',
    List<IndexColumn>? columns,
    this.unique = false,
    this.optional = false,
  }) : columns = columns ?? <IndexColumn>[];

  String schemaName;
  String indexName;
  String tableName;
  String where;
  List<IndexColumn> columns;
  bool unique;
  bool optional;

  /// Checks if the current index contains the minimum required fields to be
  /// considered valid.
  bool isValid() =>
      indexName.isNotEmpty && tableName.isNotEmpty && columns.isNotEmpty;

  /// Returns a "CREATE INDEX" SQL string from the current index parts.
  ///
  /// Returns empty string if [isValid] is false.
  String build() {
    if (!isValid()) return '';
    final StringBuffer str = StringBuffer('CREATE ');
    if (unique) str.write('UNIQUE ');
    str.write('INDEX ');
    if (optional) str.write('IF NOT EXISTS ');
    if (schemaName.isNotEmpty) str.write('`$schemaName`.');
    str.write('`$indexName` ON `$tableName` (');
    final bool multiple = columns.length > 1;
    if (multiple) str.write('\n  ');

    bool hasCol = false;
    for (final IndexColumn col in columns) {
      final String name = col.name.trim();
      if (name.isEmpty) continue;
      if (hasCol) str.write(',\n  ');
      // a name with a "(" or space is most likely an expression
      str.write(
        col.name.contains('(') || col.name.contains(' ') ? name : '`$name`',
      );
      if (col.collate.isNotEmpty) str.write(' COLLATE ${col.collate}');
      if (col.sort.isNotEmpty) str.write(' ${col.sort.toUpperCase()}');
      hasCol = true;
    }

    if (hasCol && multiple) str.write('\n');
    str.write(')');
    if (where.isNotEmpty) str.write(' WHERE $where');
    return str.toString();
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaName': schemaName,
    'indexName': indexName,
    'tableName': tableName,
    'where': where,
    'columns': columns,
    'unique': unique,
    'optional': optional,
  };
}

String _trim(String s) {
  const String chars = '`"\'[]\r\n\t\f\v ';
  int start = 0, end = s.length;
  while (start < end && chars.contains(s[start])) {
    start++;
  }
  while (end > start && chars.contains(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}

List<String> _scan(String s, String separator) {
  try {
    return (Tokenizer(s)..separators(<String>[separator])).scanAll();
  } on Exception {
    return <String>[];
  }
}

/// Parses the provided "CREATE INDEX" SQL string into an [Index].
Index parseIndex(String createIndexExpr) {
  final Index result = Index();
  final Match? m = _indexRegex.firstMatch(createIndexExpr);
  if (m == null) return result;

  result.unique = (m[1] ?? '').trim().isNotEmpty;
  // aka. "IF NOT EXISTS"
  result.optional = (m[2] ?? '').trim().isNotEmpty;

  final List<String> names = _scan(m[3]!, '.');
  if (names.length == 1) {
    result.indexName = _trim(names[0]);
  } else if (names.length == 2) {
    result.schemaName = _trim(names[0]);
    result.indexName = _trim(names[1]);
  }

  result.tableName = _trim(m[4]!);

  final List<String> rawColumns = _scan(m[5]!, ',');
  for (final String col in rawColumns) {
    final Match? c = _indexColumnRegex.firstMatch(col);
    final String name = c == null ? '' : _trim(c[1]!);
    if (name.isEmpty) {
      // unset to trigger validation error
      result.columns = <IndexColumn>[];
      break;
    }
    result.columns.add(
      IndexColumn(
        name: name,
        collate: (c![2] ?? '').trim(),
        sort: (c[3] ?? '').toUpperCase(),
      ),
    );
  }

  result.where = (m[6] ?? '').trim();
  return result;
}

/// Returns the first matching single column unique index, or null.
Index? findSingleColumnUniqueIndex(List<String> indexes, String column) {
  final String name = column.toLowerCase();
  for (final String raw in indexes) {
    final Index index = parseIndex(raw);
    if (index.unique &&
        index.columns.length == 1 &&
        index.columns[0].name.toLowerCase() == name) {
      return index;
    }
  }
  return null;
}

/// Loosely checks whether the specified column has a single column unique index
/// (WHERE statements are ignored).
@Deprecated('Use findSingleColumnUniqueIndex(indexes, column) != null')
bool hasSingleColumnUniqueIndex(String column, List<String> indexes) =>
    findSingleColumnUniqueIndex(indexes, column) != null;
