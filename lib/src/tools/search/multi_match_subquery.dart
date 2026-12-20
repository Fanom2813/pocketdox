// Ported from: tools/search/multi_match_subquery.go

import '../dbx/expression.dart';
import '../dbx/quote.dart';

/// The common fields required for a single SQL JOIN clause.
final class Join {
  Join({this.tableName = '', this.tableAlias = '', this.on});

  String tableName;
  String tableAlias;
  Expression? on;
}

/// A multi-match record subquery expression.
final class MultiMatchSubquery extends Expression {
  MultiMatchSubquery({
    this.targetTableAlias = '',
    this.fromTableName = '',
    this.fromTableAlias = '',
    this.valueIdentifier = '',
    List<Join>? joins,
    Params? params,
  }) : joins = joins ?? <Join>[],
       params = params ?? <String, Object?>{};

  String targetTableAlias;
  String fromTableName;
  String fromTableAlias;
  String valueIdentifier;
  List<Join> joins;
  Params params;

  @override
  String build(Params params) {
    if (targetTableAlias.isEmpty ||
        fromTableName.isEmpty ||
        fromTableAlias.isEmpty) {
      return '0=1';
    }
    params.addAll(this.params);

    final StringBuffer sql = StringBuffer('SELECT ')
      ..write(quoteColumnName(valueIdentifier))
      ..write(' as [[multiMatchValue]] FROM ')
      ..write(quoteTableName(fromTableName))
      ..write(' ')
      ..write(quoteTableName(fromTableAlias))
      ..write(' ');
    for (int i = 0; i < joins.length; i++) {
      final Join j = joins[i];
      if (i > 0) sql.write(' ');
      sql
        ..write('LEFT JOIN ')
        ..write(quoteTableName(j.tableName))
        ..write(' ')
        ..write(quoteTableName(j.tableAlias));
      final Expression? on = j.on;
      if (on != null) {
        sql
          ..write(' ON ')
          ..write(on.build(params));
      }
    }
    sql
      ..write(' WHERE ')
      ..write(quoteColumnName('$fromTableAlias.id'))
      ..write(' = ')
      ..write(quoteColumnName('$targetTableAlias.id'));
    return sql.toString();
  }
}
