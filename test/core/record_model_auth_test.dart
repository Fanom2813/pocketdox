// Ported from: core/record_model_auth_test.go

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/field_password.dart';
import 'package:pocketdox/src/tools/security/random.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

typedef _RecordPassword0 = ({String name, String password, bool expected});

void main() {
  test('RecordEmail', () async {
    final Record record = newRecord(newAuthCollection('test'));

    if (record.email() != '') {
      fail('Expected email ${''}, got ${record.email()}');
    }

    final String email = 'test@example.com';
    record.setEmail(email);

    if (record.email() != email) {
      fail('Expected email $email, got ${record.email()}');
    }
  });

  test('RecordEmailVisibility', () async {
    final Record record = newRecord(newAuthCollection('test'));

    if (record.emailVisibility() != false) {
      fail('Expected emailVisibility false, got ${record.emailVisibility()}');
    }

    record.setEmailVisibility(true);

    if (record.emailVisibility() != true) {
      fail('Expected emailVisibility true, got ${record.emailVisibility()}');
    }
  });

  test('RecordVerified', () async {
    final Record record = newRecord(newAuthCollection('test'));

    if (record.verified() != false) {
      fail('Expected verified false, got ${record.verified()}');
    }

    record.setVerified(true);

    if (record.verified() != true) {
      fail('Expected verified true, got ${record.verified()}');
    }
  });

  test('RecordTokenKey', () async {
    final Record record = newRecord(newAuthCollection('test'));

    if (record.tokenKey() != '') {
      fail('Expected tokenKey ${''}, got ${record.tokenKey()}');
    }

    final String tokenKey = 'example';

    record.setTokenKey(tokenKey);

    if (record.tokenKey() != tokenKey) {
      fail('Expected tokenKey $tokenKey, got ${record.tokenKey()}');
    }

    record.refreshTokenKey();

    if (record.tokenKey() == tokenKey) {
      fail('Expected tokenKey to be random generated, got $tokenKey');
    }

    if (record.tokenKey().length != 50) {
      fail('Expected 50 characters, got ${record.tokenKey().length}');
    }
  });

  group('RecordPassword', () {
    final List<_RecordPassword0> scenarios = <_RecordPassword0>[
      (name: 'empty password', password: '', expected: false),
      (name: 'non-empty password', password: '123456', expected: true),
    ];

    for (final _RecordPassword0 s in scenarios) {
      test(s.name, () async {
        final Record record = newRecord(newAuthCollection('test'));

        if (await record.validatePassword(s.password)) {
          fail('[before set] Expected password to be invalid');
        }

        record.setPassword(s.password);

        final bool result = await record.validatePassword(s.password);

        if (result != s.expected) {
          fail(
            '[after set] Expected ValidatePassword $result, got ${s.expected}',
          );
        }

        // try with a random string to ensure that not any string validates
        if (await record.validatePassword(pseudorandomString(5))) {
          fail('[random] Expected password to be invalid');
        }
      });
    }
  });

  test('RecordSetRandomPassword', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final String oldTokenKey = 'old_tokenKey';
    final Record record = newRecord(newAuthCollection('test'));
    record.setTokenKey(oldTokenKey);

    final String pass = record.setRandomPassword();

    if (pass == '') {
      fail('Expected non-empty generated random password');
    }

    if (!await record.validatePassword(pass)) {
      fail('Expected the generated random password to be valid');
    }

    if (record.tokenKey() == oldTokenKey) {
      fail('Expected token key to change');
    }

    final Field? fld = record.collection().fields.getByName(fieldNamePassword);
    if (fld is! PasswordField) {
      fail('Expected *core.PasswordField');
    }
    final PasswordField f = fld;

    // ensure that the field validators will be ignored
    f.min = 1;
    f.max = 2;
    f.pattern = '\\d+';

    f.validateValue(app, record);
  });
}
