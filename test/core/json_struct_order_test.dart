// Dart only: PocketBase has no counterpart. A Go struct is marshaled with its fields in the order of the declaration,
// but a Go map (eg. the `extra` of an OAuth2 provider) with sorted keys. Dart has to do both in the same value.
import 'dart:convert';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model_auth_options.dart';
import 'package:test/test.dart';

void main() {
  test('OAuth2 provider: struct order, sorted extra', () {
    final Collection c = newAuthCollection('test');
    c.oauth2.providers = <OAuth2ProviderConfig>[
      OAuth2ProviderConfig()
        ..name = 'a'
        ..extra = <String, Object?>{
          'z': 1,
          'a': <String, Object?>{'y': 1, 'b': 2},
        },
    ];

    final String text = c.toString();
    expect(text, contains('"name":"a"'));
    expect(text, contains('"extra":{"a":{"b":2,"y":1},"z":1}'));
    // the struct fields keep their order
    expect(text.indexOf('"clientId"'), lessThan(text.indexOf('"authURL"')));
    expect(text.indexOf('"authURL"'), lessThan(text.indexOf('"extra"')));
    // the same JSON as the API response
    expect(jsonDecode(text), isA<Map<String, Object?>>());
  });
}
