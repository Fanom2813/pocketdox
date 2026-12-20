// Ported from: tools/dbutils/select.go

import '../dbx/quote.dart';

/// Returns the alias from a column or table identifier.
/// Returns the identifier unmodified if no alias was found.
String aliasOrIdentifier(String columnOrTableIdentifier) =>
    splitAlias(columnOrTableIdentifier).$2 ?? columnOrTableIdentifier;
