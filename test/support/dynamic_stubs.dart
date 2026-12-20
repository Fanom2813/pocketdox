// Ported from: tests/dynamic_stubs.go
// (stubLogsData, stubOTPRecords and stubMFARecords)
import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/mfa_model.dart';
import 'package:pocketdox/src/core/otp_model.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/types/datetime.dart';

import 'test_app.dart';

Record _stubRecord(TestApp app, String collection, String email, String stubId) {
  final Record record = app.findAuthRecordByEmail(collection, email);
  record.setRaw('stubId', stubId);
  return record;
}

Future<void> stubOTPRecords(TestApp app) async {
  final Record superuser2 = _stubRecord(app, collectionNameSuperusers, 'test2@example.com', 'superuser2');
  final Record superuser3 = _stubRecord(app, collectionNameSuperusers, 'test3@example.com', 'superuser3');
  final Record user1 = _stubRecord(app, 'users', 'test@example.com', 'user1');

  final DateTimeValue now = nowDateTime();
  final DateTimeValue old = nowDateTime().add(const Duration(hours: -1));

  final List<(Record, List<DateTimeValue>)> stubs = <(Record, List<DateTimeValue>)>[
    (
      superuser2,
      <DateTimeValue>[
        now,
        now.add(const Duration(milliseconds: -1)),
        old,
        now.add(const Duration(milliseconds: -2)),
        old.add(const Duration(milliseconds: -1)),
      ],
    ),
    (superuser3, <DateTimeValue>[now.add(const Duration(milliseconds: -3)), now.add(const Duration(minutes: -2))]),
    (user1, <DateTimeValue>[old]),
  ];
  for (final (Record record, List<DateTimeValue> idDates) in stubs) {
    for (int i = 0; i < idDates.length; i++) {
      final OTP otp = newOTP(app);
      otp.id = '${record.getString('stubId')}_$i';
      otp.setRecordRef(record.id);
      otp.setCollectionRef(record.collection().id);
      otp.record.setPassword('test123');
      otp.record.setRaw('created', idDates[i]);
      await app.saveNoValidate(otp);
    }
  }
}

Future<void> stubMFARecords(TestApp app) async {
  final Record superuser2 = _stubRecord(app, collectionNameSuperusers, 'test2@example.com', 'superuser2');
  final Record superuser3 = _stubRecord(app, collectionNameSuperusers, 'test3@example.com', 'superuser3');
  final Record user1 = _stubRecord(app, 'users', 'test@example.com', 'user1');

  final DateTimeValue now = nowDateTime();
  final DateTimeValue old = nowDateTime().add(const Duration(hours: -1));

  final List<(Record, List<(String, DateTimeValue)>)> stubs = <(Record, List<(String, DateTimeValue)>)>[
    (
      superuser2,
      <(String, DateTimeValue)>[
        (mfaMethodOTP, now),
        (mfaMethodOTP, old),
        (mfaMethodPassword, now.add(const Duration(minutes: -2))),
        (mfaMethodPassword, now.add(const Duration(milliseconds: -1))),
        (mfaMethodOAuth2, old.add(const Duration(milliseconds: -1))),
      ],
    ),
    (
      superuser3,
      <(String, DateTimeValue)>[
        (mfaMethodOAuth2, now.add(const Duration(milliseconds: -3))),
        (mfaMethodPassword, now.add(const Duration(minutes: -3))),
      ],
    ),
    (user1, <(String, DateTimeValue)>[(mfaMethodOAuth2, old)]),
  ];
  for (final (Record record, List<(String, DateTimeValue)> data) in stubs) {
    for (int i = 0; i < data.length; i++) {
      final MFA mfa = newMFA(app);
      mfa.id = '${record.getString('stubId')}_$i';
      mfa.setRecordRef(record.id);
      mfa.setCollectionRef(record.collection().id);
      mfa.setMethod(data[i].$1);
      mfa.record.setRaw('created', data[i].$2);
      await app.saveNoValidate(mfa);
    }
  }
}

// Dart: the string literals use single quotes (the Dart SQLite build is defensive and has the
// double-quoted string literals compat disabled; the Go driver accepts them).
Future<void> stubLogsData(TestApp app) async {
  await app.auxDB().newQuery('''
		delete from {{_logs}};

		insert into {{_logs}} (
			[[id]],
			[[level]],
			[[message]],
			[[data]],
			[[created]],
			[[updated]]
		)
		values
		(
			'873f2133-9f38-44fb-bf82-c8f53b310d91',
			0,
			'test_message1',
			'{"status":200}',
			'2022-05-01 10:00:00.123Z',
			'2022-05-01 10:00:00.123Z'
		),
		(
			'f2133873-44fb-9f38-bf82-c918f53b310d',
			8,
			'test_message2',
			'{"status":400}',
			'2022-05-02 10:00:00.123Z',
			'2022-05-02 10:00:00.123Z'
		);
	''').execute();
}
