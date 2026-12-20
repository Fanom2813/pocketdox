// Ported from: tools/search/sort.go

import '../cast.dart';
import '../errors.dart';
import 'simple_field_resolver.dart';

const String randomSortKey = '@random';
const String rowidSortKey = '@rowid';

// sort field directions
const String sortAsc = 'ASC';
const String sortDesc = 'DESC';

/// A single search sort field.
final class SortField {
  const SortField(this.name, this.direction);

  final String name;
  final String direction;

  /// Resolves the sort field into a valid db sort expression.
  String buildExpr(FieldResolver fieldResolver) {
    if (name == randomSortKey) return 'RANDOM()';
    // the builtin SQLite rowid column
    if (name == rowidSortKey) return '[[_rowid_]] $direction';

    ResolverResult? result;
    try {
      result = fieldResolver.resolve(name);
    } on Exception {
      // handled below
    }

    // invalidate empty fields and non-column identifiers
    if (result == null ||
        result.params.isNotEmpty ||
        result.identifier.isEmpty ||
        result.identifier.toLowerCase() == 'null') {
      throw MessageException('invalid sort field ${goQuote(name)}');
    }
    return '${result.identifier} $direction';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'direction': direction,
  };

  @override
  bool operator ==(Object other) =>
      other is SortField && other.name == name && other.direction == direction;

  @override
  int get hashCode => Object.hash(name, direction);
}

/// Parses the provided string expression into a list of sort fields.
///
/// Example: `parseSortFromString("-name,+created")`
List<SortField> parseSortFromString(String str) => <SortField>[
  for (final String part in str.split(','))
    switch (part.trim()) {
      final String f when f.startsWith('-') => SortField(
        f.substring(1),
        sortDesc,
      ),
      final String f => SortField(
        f.startsWith('+') ? f.substring(1) : f,
        sortAsc,
      ),
    },
];
