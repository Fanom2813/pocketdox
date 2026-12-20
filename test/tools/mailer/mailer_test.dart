// Ported from: tools/mailer/mailer_test.go
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/tools/mailer/mailer.dart';
import 'package:test/test.dart';

void main() {
  group('AddressesToStrings', () {
    final List<(bool, List<Address>, List<String>)> scenarios = <(bool, List<Address>, List<String>)>[
      (
        true,
        <Address>[Address('test1@example.com', 'John Doe'), Address('test2@example.com', 'Jane Doe')],
        <String>['"John Doe" <test1@example.com>', '"Jane Doe" <test2@example.com>'],
      ),
      (
        true,
        <Address>[Address('test1@example.com', 'John Doe'), Address('test2@example.com')],
        <String>['"John Doe" <test1@example.com>', 'test2@example.com'],
      ),
      (
        false,
        <Address>[Address('test1@example.com', 'John Doe'), Address('test2@example.com', 'Jane Doe')],
        <String>['test1@example.com', 'test2@example.com'],
      ),
    ];

    for (final (bool withName, List<Address> addresses, List<String> expected) in scenarios) {
      test('${withName}_$addresses', () {
        final List<String> result = addressesToStrings(addresses, withName);

        expect(result, expected);
      });
    }
  });

  test('DetectReaderMimeType', () async {
    final String str = '#!/bin/node\n${'a' * 10000}'; // ensure that it is large enough to remain after the signature sniffing

    final (Stream<List<int>> r, String mime) = await detectReaderMimeType(Stream<List<int>>.value(utf8.encode(str)));

    const String expectedMime = 'text/javascript';
    expect(mime, expectedMime);

    final List<int> raw = <int>[await for (final List<int> chunk in r) ...chunk];

    expect(utf8.decode(raw), str);
  });
}
