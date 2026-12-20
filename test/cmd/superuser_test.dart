// Ported from: cmd/superuser_test.go
//
// Dart: the commands print to stdout like in Go; Command.execute takes the arguments directly (Go: SetArgs + Execute).
import 'package:pocketdox/src/cmd/command.dart';
import 'package:pocketdox/src/cmd/superuser.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/collection_query.dart';
import 'package:pocketdox/src/core/otp_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:test/test.dart';

import '../support/test_app.dart';

typedef _Row = (String name, String email, String password, bool expectError);

Future<bool> _hasErr(TestApp app, List<String> args) async {
  final Command command = newSuperuserCommand(app);
  try {
    await command.execute(args);
    return false;
  } on Object {
    return true;
  }
}

void _passwordScenarios(String groupName, String subcommand, List<_Row> rows) {
  group(groupName, () {
    late TestApp app;

    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    for (final _Row s in rows) {
      test(s.$1, () async {
        final bool hasErr = await _hasErr(app, <String>[
          subcommand,
          s.$2,
          s.$3,
        ]);
        expect(hasErr, s.$4);

        if (hasErr) return;

        // check whether the superuser account was actually changed
        final Record superuser = app.findAuthRecordByEmail(
          collectionNameSuperusers,
          s.$2,
        );
        expect(
          await superuser.validatePassword(s.$3),
          isTrue,
          reason: 'Expected the superuser password to match',
        );
      });
    }
  });
}

void main() {
  _passwordScenarios('SuperuserUpsertCommand', 'upsert', <_Row>[
    ('empty email and password', '', '', true),
    ('empty email', '', '1234567890', true),
    ('invalid email', 'invalid', '1234567890', true),
    ('empty password', 'test@example.com', '', true),
    ('short password', 'test_new@example.com', '1234567', true),
    ('existing user', 'test@example.com', '1234567890!', false),
    ('new user', 'test_new@example.com', '1234567890!', false),
  ]);

  _passwordScenarios('SuperuserCreateCommand', 'create', <_Row>[
    ('empty email and password', '', '', true),
    ('empty email', '', '1234567890', true),
    ('invalid email', 'invalid', '1234567890', true),
    ('duplicated email', 'test@example.com', '1234567890', true),
    ('empty password', 'test@example.com', '', true),
    ('short password', 'test_new@example.com', '1234567', true),
    ('valid email and password', 'test_new@example.com', '12345678', false),
  ]);

  _passwordScenarios('SuperuserUpdateCommand', 'update', <_Row>[
    ('empty email and password', '', '', true),
    ('empty email', '', '1234567890', true),
    ('invalid email', 'invalid', '1234567890', true),
    ('nonexisting superuser', 'test_missing@example.com', '1234567890', true),
    ('empty password', 'test@example.com', '', true),
    ('short password', 'test_new@example.com', '1234567', true),
    ('valid email and password', 'test@example.com', '12345678', false),
  ]);

  group('SuperuserDeleteCommand', () {
    late TestApp app;

    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('empty email', '', true),
      ('invalid email', 'invalid', true),
      ('nonexisting superuser', 'test_missing@example.com', false),
      ('existing superuser', 'test@example.com', false),
    ];

    for (final (String name, String email, bool expectError) in scenarios) {
      test(name, () async {
        final bool hasErr = await _hasErr(app, <String>['delete', email]);
        expect(hasErr, expectError);

        if (hasErr) return;

        expect(
          () => app.findAuthRecordByEmail(collectionNameSuperusers, email),
          throwsA(isA<Object>()),
          reason: 'Expected the superuser account to be deleted',
        );
      });
    }
  });

  group('SuperuserOTPCommand', () {
    late TestApp app;
    late Collection superusersCollection;

    setUpAll(() async {
      app = await newTestApp();
      superusersCollection = app.findCollectionByNameOrId(
        collectionNameSuperusers,
      );

      // remove all existing otps
      for (final OTP otp in app.findAllOTPsByCollection(superusersCollection)) {
        await app.delete(otp);
      }
    });
    tearDownAll(() => app.cleanup());

    final List<(String, String, bool, bool)> scenarios =
        <(String, String, bool, bool)>[
          ('empty email', '', true, true),
          ('invalid email', 'invalid', true, true),
          ('nonexisting superuser', 'test_missing@example.com', true, true),
          ('existing superuser', 'test@example.com', true, false),
          (
            'existing superuser with disabled OTP',
            'test@example.com',
            false,
            true,
          ),
        ];

    for (final (String name, String email, bool enabled, bool expectError)
        in scenarios) {
      test(name, () async {
        superusersCollection.otp.enabled = enabled;
        await app.saveNoValidate(superusersCollection);

        final bool hasErr = await _hasErr(app, <String>['otp', email]);
        expect(hasErr, expectError);

        if (hasErr) return;

        final Record superuser = app.findAuthRecordByEmail(
          superusersCollection,
          email,
        );
        expect(app.findAllOTPsByRecord(superuser), hasLength(1));
      });
    }
  });

  group('SuperuserIPsCommand', () {
    late TestApp app;

    setUpAll(() async => app = await newTestApp());
    tearDownAll(() => app.cleanup());

    final List<(String, List<String>, bool)> scenarios =
        <(String, List<String>, bool)>[
          ('no ips', <String>[], false),
          ('invalid ips', <String>['127.0.0.1', 'invalid'], true),
          ('valid ips', <String>['127.0.0.1', '::1', '127.0.0.1/24'], false),
        ];

    for (final (String name, List<String> ips, bool expectError) in scenarios) {
      test(name, () async {
        final bool hasErr = await _hasErr(app, <String>['ips', ...ips]);
        expect(hasErr, expectError);

        if (hasErr) return;

        final List<String> settingIPs = app.settings().superuserIPs;

        expect(settingIPs, hasLength(ips.length), reason: '$settingIPs');
        for (final String ip in settingIPs) {
          expect(
            ips,
            contains(ip),
            reason: 'Missing expected ip "$ip" ($settingIPs)',
          );
        }
      });
    }
  });
}
