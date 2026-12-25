// Ported from: tools/search/provider.go
//
// Difference: the count and the items query run one after the other, because
// reads are synchronous on the connection of the isolate.

import 'dart:convert';

import 'package:dox_annotation/dox_annotation.dart';

import '../cast.dart';
import '../dbutils/select.dart';
import '../dbx/executor.dart';
import '../dbx/select.dart';
import '../errors.dart';
import '../inflector/inflector.dart';
import 'filter.dart';
import 'simple_field_resolver.dart';
import 'sort.dart';

/// The default number of returned search result items.
const int defaultPerPage = 30;

/// The default filter expressions limit.
const int defaultFilterExprLimit = 200;

/// The default sort expressions limit.
const int defaultSortExprLimit = 8;

/// The max allowed search result items returned in a single page.
const int maxPerPage = 1000;

/// The max allowed individual search filter parsable length.
const int maxFilterLength = 3500;

/// The max allowed individual sort field parsable length.
const int maxSortFieldLength = 255;

// Common search errors.
const MessageException errEmptyQuery = MessageException(
  'search query is not set',
);
const MessageException errSortExprLimit = MessageException(
  'max sort expressions limit reached',
);
const MessageException errFilterExprLimit = MessageException(
  'max filter expressions limit reached',
);
const MessageException errFilterLengthLimit = MessageException(
  'max filter length limit reached',
);
const MessageException errSortFieldLengthLimit = MessageException(
  'max sort field length limit reached',
);

// URL search query params
const String pageQueryParam = 'page';
const String perPageQueryParam = 'perPage';
const String sortQueryParam = 'sort';
const String filterQueryParam = 'filter';
const String skipTotalQueryParam = 'skipTotal';

/// The returned search result structure.
class Result implements JsonWritable {
  Result({
    required this.items,
    this.page = 0,
    this.perPage = 0,
    this.totalItems = 0,
    this.totalPages = 0,
  });

  List<Object?> items;
  int page;
  int perPage;

  /// -1 when the total is skipped.
  int totalItems;
  int totalPages;

  Map<String, Object?> toJson() => <String, Object?>{
    'items': items,
    'page': page,
    'perPage': perPage,
    'totalItems': totalItems,
    'totalPages': totalPages,
  };

  @override
  void writeJson(JsonWriter writer) {
    writer
      ..startObject()
      ..key('items')
      ..value(items);
    writeTotals(writer);
    writer.endObject();
  }

  /// Writes the fields after the items.
  void writeTotals(JsonWriter writer) => writer
    ..key('page')
    ..integer(page)
    ..key('perPage')
    ..integer(perPage)
    ..key('totalItems')
    ..integer(totalItems)
    ..key('totalPages')
    ..integer(totalPages);
}

/// A single configured search provider instance.
///
/// ```dart
/// final Result result = Provider(SimpleFieldResolver(<String>['id', 'name']))
///     .query(db.select().from(<String>['user']))
///     .parseAndExec('page=2&filter=id>0&sort=-email');
/// ```
class Provider {
  Provider(this._fieldResolver);

  final FieldResolver _fieldResolver;
  SelectQuery? _query;
  String _countCol = 'id';
  SelectQuery? Function(SelectQuery query, bool filtered)? _countQuery;
  List<SortField> _sort = <SortField>[];
  List<FilterData> _filter = <FilterData>[];
  int _page = 1;
  int _perPage = defaultPerPage;
  bool _skipTotal = false;
  int _maxFilterExprLimit = defaultFilterExprLimit;
  int _maxSortExprLimit = defaultSortExprLimit;

  /// Changes the default max allowed filter expressions.
  ///
  /// Note that currently the limit is applied individually for each separate
  /// filter.
  Provider maxFilterExprLimit(int max) {
    _maxFilterExprLimit = max;
    return this;
  }

  /// Changes the default max allowed sort expressions.
  Provider maxSortExprLimit(int max) {
    _maxSortExprLimit = max;
    return this;
  }

  /// Sets the base query that will be used to fetch the search items.
  Provider query(SelectQuery query) {
    _query = query;
    return this;
  }

  /// Sets whether to skip the query for the total.
  Provider skipTotal(bool skipTotal) {
    _skipTotal = skipTotal;
    return this;
  }

  /// Changes the default column (id) that is used to generate the COUNT SQL
  /// query statement.
  ///
  /// This field is ignored if skipTotal is true.
  Provider countCol(String name) {
    _countCol = name;
    return this;
  }

  /// Dart only: a faster query for the total. It gets the query of the items, and whether the client gave a filter.
  /// With null the usual one runs.
  Provider countQuery(SelectQuery? Function(SelectQuery query, bool filtered) build) {
    _countQuery = build;
    return this;
  }

  /// Sets the page. It is normalized during [exec].
  Provider page(int page) {
    _page = page;
    return this;
  }

  /// Sets the items per page. It is normalized during [exec].
  Provider perPage(int perPage) {
    _perPage = perPage;
    return this;
  }

  Provider sort(List<SortField> sort) {
    _sort = sort;
    return this;
  }

  Provider addSort(SortField field) {
    _sort = <SortField>[..._sort, field];
    return this;
  }

  Provider filter(List<FilterData> filter) {
    _filter = filter;
    return this;
  }

  /// Adds a filter. An empty one is ignored.
  Provider addFilter(FilterData filter) {
    if (filter.raw.isNotEmpty) _filter = <FilterData>[..._filter, filter];
    return this;
  }

  /// Parses the search query parameter from the provided query string and assigns
  /// the found fields to the current search provider.
  ///
  /// The data from the "sort" and "filter" query parameters are appended to the
  /// existing provider's sort and filter fields.
  void parse(String urlQuery) {
    final Map<String, String> params = _parseQuery(urlQuery);

    final String? skip = _notEmpty(params[skipTotalQueryParam]);
    if (skip != null) {
      skipTotal(
        parseBool(skip) ??
            (throw MessageException(
              'strconv.ParseBool: parsing ${goQuote(skip)}: invalid syntax',
            )),
      );
    }
    final String? page = _notEmpty(params[pageQueryParam]);
    if (page != null) _page = _atoi(page);

    final String? perPage = _notEmpty(params[perPageQueryParam]);
    if (perPage != null) _perPage = _atoi(perPage);

    final String? sort = _notEmpty(params[sortQueryParam]);
    if (sort != null) {
      _sort = <SortField>[..._sort, ...parseSortFromString(sort)];
    }
    addFilter(FilterData(params[filterQueryParam] ?? ''));
  }

  static String? _notEmpty(String? s) => s == null || s.isEmpty ? null : s;

  static int _atoi(String s) =>
      atoi(s) ??
      (throw MessageException(
        'strconv.Atoi: parsing ${goQuote(s)}: invalid syntax',
      ));

  /// Executes the search provider.
  ///
  /// The items are the rows as maps, or what [hydrate] makes from the rows.
  Result exec([List<Object?> Function(QueryRows rows)? hydrate]) {
    final SelectQuery? base = _query;
    if (base == null) throw errEmptyQuery;

    final SelectQuery modelsQuery = base.clone();

    // build filters
    for (final FilterData f in _filter) {
      if (f.raw.length * 3 > maxFilterLength &&
          byteLength(f.raw) > maxFilterLength) {
        throw errFilterLengthLimit;
      }
      modelsQuery.andWhere(
        f.buildExprWithLimit(_fieldResolver, _maxFilterExprLimit),
      );
    }

    // apply sorting
    if (_sort.length > _maxSortExprLimit) throw errSortExprLimit;
    for (final SortField sortField in _sort) {
      if (byteLength(sortField.name) > maxSortFieldLength) {
        throw errSortFieldLengthLimit;
      }
      String expr = sortField.buildExpr(_fieldResolver);
      // ensure that _rowid_ expressions are always prefixed with the first FROM
      // table
      if (sortField.name == rowidSortKey && !expr.contains('.')) {
        final List<String> from = modelsQuery.info().from;
        if (from.isNotEmpty) expr = '[[${columnify(from[0])}]].$expr';
      }
      modelsQuery.andOrderBy(<String>[expr]);
    }

    // apply field resolver query modifications (if any)
    _fieldResolver.updateQuery(modelsQuery);

    if (_page <= 0) _page = 1;
    if (_perPage <= 0) {
      _perPage = defaultPerPage;
    } else if (_perPage > maxPerPage) {
      _perPage = maxPerPage;
    }

    // negative value to differentiate from the zero default
    int totalItems = -1;
    int totalPages = -1;
    if (!_skipTotal) {
      String countCol = _countCol;
      final List<String> from = modelsQuery.info().from;
      if (from.isNotEmpty) countCol = '${aliasOrIdentifier(from[0])}.$countCol';

      final SelectQuery count =
          _countQuery?.call(modelsQuery, _filter.isNotEmpty) ??
          modelsQuery
              .clone()
              .distinct(false)
              .select(<String>['COUNT(DISTINCT [[$countCol]])'])
              .groupBy(const <String>[])
              .orderBy(const <String>[]);
      totalItems = toInt(count.row()[0]);
      totalPages = (totalItems + _perPage - 1) ~/ _perPage;
    }

    // apply pagination to the original query and fetch the models
    final QueryRows rows = modelsQuery
        .limit(_perPage)
        .offset(_perPage * (_page - 1))
        .rows();

    return Result(
      items: hydrate != null
          ? hydrate(rows)
          : <Object?>[for (final List<Object?> r in rows.rows) DbRow(rows, r)],
      page: _page,
      perPage: _perPage,
      totalItems: totalItems,
      totalPages: totalPages,
    );
  }

  /// Triggers both [parse] and [exec] in a single call.
  Result parseAndExec(
    String urlQuery, [
    List<Object?> Function(QueryRows rows)? hydrate,
  ]) {
    parse(urlQuery);
    return exec(hydrate);
  }
}

/// Same as Go's `url.ParseQuery`, with the first value of each param.
Map<String, String> _parseQuery(String query) {
  final Map<String, String> result = <String, String>{};
  for (final String part in query.split('&')) {
    if (part.isEmpty) continue;
    if (part.contains(';')) {
      throw const MessageException('invalid semicolon separator in query');
    }
    final int eq = part.indexOf('=');
    final String key = _unescape(eq < 0 ? part : part.substring(0, eq));
    final String value = eq < 0 ? '' : _unescape(part.substring(eq + 1));
    result.putIfAbsent(key, () => value);
  }
  return result;
}

final RegExp _badEscape = RegExp('%(?![0-9a-fA-F]{2}).{0,2}', dotAll: true);

String _unescape(String s) {
  if (!s.contains('%')) return s.contains('+') ? s.replaceAll('+', ' ') : s;
  final String? bad = _badEscape.stringMatch(s);
  if (bad != null) {
    throw MessageException('invalid URL escape ${goQuote(bad)}');
  }
  final List<int> bytes = <int>[];
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c == 0x25) {
      bytes.add(int.parse(s.substring(i + 1, i + 3), radix: 16));
      i += 2;
    } else if (c == 0x2B) {
      bytes.add(0x20);
    } else if (c < 0x80) {
      bytes.add(c);
    } else {
      // the rest of a not ASCII text until the next ASCII character
      int end = i + 1;
      while (end < s.length && s.codeUnitAt(end) >= 0x80) {
        end++;
      }
      bytes.addAll(utf8.encode(s.substring(i, end)));
      i = end - 1;
    }
  }
  return utf8.decode(bytes, allowMalformed: true);
}
