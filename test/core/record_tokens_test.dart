// Ported from: core/record_tokens_test.go
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/tools/security/jwt.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  test('NewStaticAuthToken', () async {
    await _testRecordToken(
      tokenTypeAuth,
      (Record record) => record.newStaticAuthToken(),
      <String, Object?>{tokenClaimRefreshable: false},
    );
  });

  group('NewStaticAuthTokenWithCustomDuration', () {
    const int tolerance = 1; // in sec

    final List<int> durations = <int>[-100, 0, 100];

    for (int i = 0; i < durations.length; i++) {
      final int d = durations[i];
      test('${i}_$d', () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final Record user = app.findAuthRecordByEmail(
          'users',
          'test@example.com',
        );

        final DateTime now = DateTime.now();

        final Duration duration = Duration(seconds: d);

        final String token = user.newStaticAuthToken(duration);

        final Map<String, dynamic> claims = parseUnverifiedJWT(token);

        final int exp = (claims['exp'] as num).toInt();

        Duration expectedDuration = duration;
        // should fallback to the collection setting
        if (expectedDuration <= Duration.zero) {
          expectedDuration = user.collection().authToken.durationTime();
        }
        final int expectedMinExp =
            now.add(expectedDuration).millisecondsSinceEpoch ~/ 1000 -
            tolerance;
        final int expectedMaxExp =
            now.add(expectedDuration).millisecondsSinceEpoch ~/ 1000 +
            tolerance;

        if (exp < expectedMinExp) {
          fail(
            'Expected token exp to be greater than $expectedMinExp, got $exp',
          );
        }

        if (exp > expectedMaxExp) {
          fail('Expected token exp to be less than $expectedMaxExp, got $exp');
        }
      });
    }
  });

  test('NewAuthToken', () async {
    await _testRecordToken(
      tokenTypeAuth,
      (Record record) => record.newAuthToken(),
      <String, Object?>{tokenClaimRefreshable: true},
    );
  });

  test('NewVerificationToken', () async {
    await _testRecordToken(
      tokenTypeVerification,
      (Record record) => record.newVerificationToken(),
      null,
    );
  });

  test('NewPasswordResetToken', () async {
    await _testRecordToken(
      tokenTypePasswordReset,
      (Record record) => record.newPasswordResetToken(),
      null,
    );
  });

  test('NewEmailChangeToken', () async {
    await _testRecordToken(
      tokenTypeEmailChange,
      (Record record) => record.newEmailChangeToken('new@example.com'),
      null,
    );
  });

  test('NewFileToken', () async {
    await _testRecordToken(
      tokenTypeFile,
      (Record record) => record.newFileToken(),
      null,
    );
  });
}

Future<void> _testRecordToken(
  String tokenType,
  String Function(Record record) tokenFunc,
  Map<String, Object?>? expectedClaims,
) async {
  final TestApp app = await newTestApp();
  addTearDown(app.cleanup);

  final Record demo1 = app.findRecordById('demo1', '84nmscqy84lsi1t');

  final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

  // non-auth record
  expect(
    () => tokenFunc(demo1),
    throwsA(anything),
    reason: 'Expected error for non-auth records',
  );

  // auth record
  {
    final String token = tokenFunc(user);

    Record? tokenRecord;
    try {
      tokenRecord = app.findAuthRecordByToken(token, <String>[tokenType]);
    } on Exception {
      tokenRecord = null;
    }
    if (tokenRecord == null || tokenRecord.id != user.id) {
      fail('Expected auth record\n$user\ngot\n$tokenRecord');
    }

    if (expectedClaims != null && expectedClaims.isNotEmpty) {
      final Map<String, dynamic> claims = parseUnverifiedJWT(token);
      expectedClaims.forEach((String k, Object? v) {
        if (claims[k] != v) {
          fail('Expected claim "$k" with value $v, got ${claims[k]}');
        }
      });
    }
  }

  // empty signing key
  {
    user.setTokenKey('');
    // Go resets the whole collection struct (`*collection = core.Collection{}`), which empties every token secret
    final Collection collection = user.collection();
    collection.authToken.secret = '';
    collection.verificationToken.secret = '';
    collection.passwordResetToken.secret = '';
    collection.emailChangeToken.secret = '';
    collection.fileToken.secret = '';

    expect(
      () => tokenFunc(user),
      throwsA(anything),
      reason: 'Expected empty signing key error',
    );
  }
}
