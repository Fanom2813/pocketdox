// Ported from: tools/search/token_functions_test.go
import 'package:pocketdox/src/core/db_connect.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/fexpr/scanner.dart';
import 'package:pocketdox/src/tools/search/simple_field_resolver.dart';
import 'package:pocketdox/src/tools/search/token_functions.dart';
import 'package:pocketdox/src/tools/security/random.dart';
import 'package:test/test.dart';

typedef _Resolver = ResolverResult Function(Token t);

ResolverResult _baseTokenResolver(Token t) {
  final String placeholder = 't${pseudorandomString(5)}';
  return ResolverResult(identifier: '{:$placeholder}', params: <String, Object?>{placeholder: t.literal});
}

ResolverResult _failingResolver(Token t) => throw const MessageException('test');

Token _tok(TokenType type, String literal) => Token(type, literal);

List<Token> _nums(List<String> literals) => <Token>[for (final String l in literals) _tok(TokenType.number, l)];

List<Token> _texts(int total) => <Token>[for (int i = 1; i <= total; i++) _tok(TokenType.text, '$i')];

typedef _Scenario = (String name, List<Token> args, _Resolver resolver, ResolverResult? result, bool expectErr);

/// testCompareResults compares the expected and the actual resolver results.
void _testCompareResults(ResolverResult? a, ResolverResult? b) {
  expect(b == null, a == null, reason: 'Expected aIsNil and bIsNil to be the same');

  if (a == null || b == null) {
    return;
  }

  expect(b.afterBuild == null, a.afterBuild == null);

  final Params emptyParams = <String, Object?>{};
  final String aAfterBuild = a.afterBuild?.call(newExp('test')).build(Map<String, Object?>.of(a.params)) ?? '';
  final String bAfterBuild = b.afterBuild?.call(newExp('test')).build(Map<String, Object?>.of(a.params)) ?? '';
  expect(bAfterBuild, aAfterBuild);

  final String aMulti = a.multiMatchSubQuery?.build(Map<String, Object?>.of(a.params)) ?? '';
  final String bMulti = b.multiMatchSubQuery?.build(Map<String, Object?>.of(b.params)) ?? '';
  expect(bMulti, aMulti);
  expect(emptyParams, isEmpty);

  expect(b.nullFallback, a.nullFallback);

  expect(b.params.length, a.params.length, reason: 'Expected equal number of params');

  // loose placeholders replacement
  String aResolved = a.identifier;
  a.params.forEach((String k, Object? v) => aResolved = aResolved.replaceAll('{:$k}', '$v'));
  String bResolved = b.identifier;
  b.params.forEach((String k, Object? v) => bResolved = bResolved.replaceAll('{:$k}', '$v'));
  expect(bResolved, aResolved, reason: 'Expected resolved identifiers to match');
}

void _runScenarios(TokenFunction fn, List<_Scenario> scenarios) {
  for (final _Scenario s in scenarios) {
    test(s.$1, () {
      ResolverResult? result;
      bool hasErr = false;
      try {
        result = fn(s.$3, s.$2);
      } on Object {
        hasErr = true;
      }

      expect(hasErr, s.$5);

      _testCompareResults(s.$4, result);
    });
  }
}

void main() {
  group('TokenFunctionsGeoDistance', () {
    final TokenFunction? fn = tokenFunctions['geoDistance'];
    test('registered', () => expect(fn, isNotNull, reason: 'Expected geoDistance token function to be registered.'));

    const String identifier =
        '(6371 * acos(min(1, max(-1, cos(radians({:latA})) * cos(radians({:latB})) * cos(radians({:lonB}) - radians({:lonA})) + sin(radians({:latA})) * sin(radians({:latB}))))))';

    final List<_Scenario> scenarios = <_Scenario>[
      ('no args', <Token>[], _baseTokenResolver, null, true),
      ('< 4 args', _nums(<String>['1', '2', '3']), _baseTokenResolver, null, true),
      ('> 4 args', _nums(<String>['1', '2', '3', '4', '5']), _baseTokenResolver, null, true),
      (
        'unsupported function argument',
        <Token>[_tok(TokenType.function, '1'), _tok(TokenType.number, '2'), _tok(TokenType.number, '3'), _tok(TokenType.number, '4')],
        _baseTokenResolver,
        null,
        true,
      ),
      (
        'unsupported text argument',
        <Token>[_tok(TokenType.text, '1'), _tok(TokenType.number, '2'), _tok(TokenType.number, '3'), _tok(TokenType.number, '4')],
        _baseTokenResolver,
        null,
        true,
      ),
      ('4 valid arguments but with resolver error', _nums(<String>['1', '2', '3', '4']), _failingResolver, null, true),
      (
        '4 valid arguments',
        _nums(<String>['1', '2', '3', '4']),
        _baseTokenResolver,
        ResolverResult(
          nullFallback: NullFallbackPreference.disabled,
          identifier: identifier,
          params: <String, Object?>{'lonA': 1, 'latA': 2, 'lonB': 3, 'latB': 4},
        ),
        false,
      ),
      (
        'mixed arguments',
        <Token>[_tok(TokenType.identifier, 'null'), _tok(TokenType.number, '2'), _tok(TokenType.identifier, 'false'), _tok(TokenType.number, '4')],
        _baseTokenResolver,
        ResolverResult(
          nullFallback: NullFallbackPreference.disabled,
          identifier: identifier,
          params: <String, Object?>{'lonA': 'null', 'latA': 2, 'lonB': false, 'latB': 4},
        ),
        false,
      ),
    ];

    _runScenarios((ResolverResult Function(Token) r, List<Token> a) => fn!(r, a), scenarios);
  });

  group('TokenFunctionsGeoDistanceExec', () {
    final TokenFunction fn = tokenFunctions['geoDistance']!;

    final List<(String, List<String>, String)> scenarios = <(String, List<String>, String)>[
      ('distinct points', <String>['23.23033854945808', '42.713146090563384', '23.44920680886216', '42.7078484153991'], '17.89'),
      // 8 is an example latitude where rounding happens to result in > 1.0
      ('identical points (rounding check with 8 lat)', <String>['0', '8', '0', '8'], '0.00'),
      // 45 is an example latitude where rounding happens to result in > 1.0
      ('identical points (rounding check with 45 lat)', <String>['0', '45', '0', '45'], '0.00'),
    ];

    for (final (String name, List<String> coords, String expected) in scenarios) {
      test(name, () {
        final DbConnection conn = DbConnection(':memory:');

        final ResolverResult result = fn(_baseTokenResolver, _nums(coords));

        final List<double> column = Builder(conn).newQuery('select ${result.identifier}').bind(result.params).column<double>();

        expect(column.length, 1, reason: 'Expected exactly 1 column value as result, got $column');

        expect(column[0].toStringAsFixed(2), expected);
      });
    }
  });

  group('TokenFunctionsStrftime', () {
    final TokenFunction? fn = tokenFunctions['strftime'];
    test('registered', () => expect(fn, isNotNull, reason: 'Expected strftime token function to be registered.'));

    ResolverResult expectedResult(String identifier, Map<String, Object?> params) =>
        ResolverResult(nullFallback: NullFallbackPreference.enforced, identifier: identifier, params: params);

    List<Token> two(TokenType second) => <Token>[_tok(TokenType.text, '1'), _tok(second, '2')];

    List<Token> four(TokenType last) => <Token>[
      _tok(TokenType.text, '1'), // valid format
      _tok(TokenType.text, '2'), // valid time-value
      _tok(TokenType.text, '3'), // valid modifier
      _tok(last, '4'),
    ];

    final List<_Scenario> scenarios = <_Scenario>[
      ('no args', <Token>[], _baseTokenResolver, null, true),

      // format arg
      // -----------------------------------------------------------
      ('(format arg) invalid token type function', <Token>[_tok(TokenType.function, 'abc')], _baseTokenResolver, null, true),
      ('(format arg) invalid token type ws', <Token>[_tok(TokenType.whitespace, 'abc')], _baseTokenResolver, null, true),
      ('(format arg) invalid token type number', <Token>[_tok(TokenType.number, 'abc')], _baseTokenResolver, null, true),
      ('(format arg) invalid token type identifier', <Token>[_tok(TokenType.identifier, 'abc')], _baseTokenResolver, null, true),
      (
        '(format arg) valid token type text',
        <Token>[_tok(TokenType.text, 'abc')],
        _baseTokenResolver,
        expectedResult('strftime({:format})', <String, Object?>{'format': 'abc'}),
        false,
      ),

      // format + time-value args
      // -----------------------------------------------------------
      ('(format arg) invalid token type function', two(TokenType.function), _baseTokenResolver, null, true),
      ('(format arg) invalid token type ws', two(TokenType.whitespace), _baseTokenResolver, null, true),
      (
        '(format arg) valid token type number',
        two(TokenType.number),
        _baseTokenResolver,
        expectedResult('strftime({:format},{:time})', <String, Object?>{'format': '1', 'time': '2'}),
        false,
      ),
      (
        '(format arg) valid token type identifier',
        two(TokenType.identifier),
        _baseTokenResolver,
        expectedResult('strftime({:format},{:time})', <String, Object?>{'format': '1', 'time': '2'}),
        false,
      ),
      (
        '(format arg) valid token type text',
        two(TokenType.text),
        _baseTokenResolver,
        expectedResult('strftime({:format},{:time})', <String, Object?>{'format': '1', 'time': '2'}),
        false,
      ),

      // format + time-value + modifier args
      // -----------------------------------------------------------
      ('(modifiers arg) invalid token type function', four(TokenType.function), _baseTokenResolver, null, true),
      ('(modifiers arg) invalid token type ws', four(TokenType.whitespace), _baseTokenResolver, null, true),
      ('(modifiers arg) valid token type number', four(TokenType.number), _baseTokenResolver, null, true),
      ('(modifiers arg) valid token type identifier', four(TokenType.identifier), _baseTokenResolver, null, true),
      (
        '(modifiers arg) valid token type text',
        four(TokenType.text),
        _baseTokenResolver,
        expectedResult('strftime({:format},{:time},{:m1},{:m2})', <String, Object?>{'format': '1', 'time': '2', 'm1': '3', 'm2': '4'}),
        false,
      ),

      // -----------------------------------------------------------
      (
        '= 10 args limit',
        _texts(10),
        _baseTokenResolver,
        expectedResult('strftime({:format},{:time},{:m1},{:m2},{:m3},{:m4},{:m5},{:m6},{:m7},{:m8})', <String, Object?>{
          'format': '1',
          'time': '2',
          'm1': '3',
          'm2': '4',
          'm3': '5',
          'm4': '6',
          'm5': '7',
          'm6': '8',
          'm7': '9',
          'm8': '10',
        }),
        false,
      ),
      ('> 10 args limit', _texts(11), _baseTokenResolver, null, true),
      ('valid arguments but with resolver error', _texts(3), _failingResolver, null, true),
    ];

    _runScenarios((ResolverResult Function(Token) r, List<Token> a) => fn!(r, a), scenarios);
  });

  test('TokenFunctionsStrftimeExec', () {
    final DbConnection conn = DbConnection(':memory:');

    final TokenFunction fn = tokenFunctions['strftime']!;

    final ResolverResult result = fn(_baseTokenResolver, <Token>[
      _tok(TokenType.text, '%Y-%m'),
      _tok(TokenType.text, '2026-01-02 01:02:03.456Z'),
      _tok(TokenType.text, '+1 years'),
      _tok(TokenType.text, '+5 months'),
    ]);

    final List<String> column = Builder(conn).newQuery('select ${result.identifier}').bind(result.params).column<String>();

    expect(column.length, 1, reason: 'Expected exactly 1 column value as result, got $column');

    expect(column[0], '2027-06');
  });
}
