// Ported from: forms/record_upsert_test.go
//
// Not ported: TestRecordUpsertDrySubmitFailure, TestRecordUpsertDrySubmitCreateSuccess and
// TestRecordUpsertDrySubmitUpdateSuccess, because the deprecated RecordUpsert.DrySubmit does not exist
// in the Dart port (see the header of lib/src/forms/record_upsert.dart).
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/collection_query.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_auth.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/forms/record_upsert.dart';
import 'package:pocketdox/src/tools/filesystem/file.dart' as filesystem;
import 'package:pocketdox/src/tools/types/json_raw.dart' show encodeJson;
import 'package:test/test.dart';

import '../support/test_app.dart';
import '../support/validation_errors.dart';

typedef _LoadCase = ({
  String name,
  Map<String, Object?> data,
  String col,
  bool manager,
  bool superuser,
  List<String> expected,
  List<String> notExpected,
});

typedef _ValCase = ({
  String name,
  String record,
  Map<String, Object?> data,
  bool managerAccess,
  List<String> expectedErrors,
});

void main() {
  test('RecordUpsertLoad', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Collection demo1Col = testApp.findCollectionByNameOrId('demo1');
    final Collection usersCol = testApp.findCollectionByNameOrId('users');

    final filesystem.File file = filesystem.newFileFromBytes('test'.codeUnits, 'test.txt');

    final List<_LoadCase> scenarios = <_LoadCase>[
      (
        name: 'base collection record',
        data: <String, Object?>{'text': 'test_text', 'custom': '123', 'number': '456', 'select_many+': <String>['optionB', 'optionC'], 'created': '2022-01:01 10:00:00.000Z', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789'},
        col: 'demo1Col',
        manager: false,
        superuser: false,
        expected: <String>['"text":"test_text"', '"number":456', '"select_many":["optionB","optionC"]', '"created":""', '"updated":""', '"json":null'],
        notExpected: <String>['"custom"', '"password"', '"oldPassword"', '"passwordConfirm"', '"select_many-"', '"select_many+"'],
      ),
      (
        name: 'auth collection record',
        data: <String, Object?>{'email': 'test@example.com', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789'},
        col: 'usersCol',
        manager: false,
        superuser: false,
        expected: <String>['"email":"test@example.com"', '"password":"456"'],
        notExpected: <String>['"oldPassword"', '"passwordConfirm"'],
      ),
      (
        name: 'hidden fields (manager)',
        data: <String, Object?>{'email': 'test@example.com', 'tokenKey': 'abc', 'password': '456', 'oldPassword': '123', 'passwordConfirm': '789'},
        col: 'usersCol',
        manager: true,
        superuser: false,
        expected: <String>['"email":"test@example.com"', '"tokenKey":""', '"password":"456"'],
        notExpected: <String>['"oldPassword"', '"passwordConfirm"'],
      ),
      (
        name: 'hidden fields (superuser)',
        data: <String, Object?>{'email': 'test@example.com', 'tokenKey': 'abc', 'password': '456', 'oldPassword': '123', 'passwordConfirm': '789'},
        col: 'usersCol',
        manager: false,
        superuser: true,
        expected: <String>['"email":"test@example.com"', '"tokenKey":"abc"', '"password":"456"'],
        notExpected: <String>['"oldPassword"', '"passwordConfirm"'],
      ),
      (
        name: 'with file field',
        data: <String, Object?>{'file_one': file, 'url': file},
        col: 'demo1Col',
        manager: false,
        superuser: false,
        expected: <String>['"file_one":{', '"originalName":"test.txt"', '"url":""'],
        notExpected: <String>[],
      ),
    ];

    for (final _LoadCase s in scenarios) {
      final Record record = newRecord(s.col == 'demo1Col' ? demo1Col : usersCol);
      final RecordUpsert form = RecordUpsert(testApp, record);

      if (s.manager) {
        form.grantManagerAccess();
      }

      if (s.superuser) {
        form.grantSuperuserAccess();
      }

      // ensure that the form access level was updated
      if (!form.hasManageAccess() && (s.superuser || s.manager)) {
        fail('[${s.name}] Expected the form to have manage access level (manager or superuser)');
      }

      form.load(s.data);

      final Map<String, Object?> loaded = <String, Object?>{...record.fieldsData(), ...record.customData()};

      final String rawStr = encodeJson(loaded);

      for (final String str in s.expected) {
        if (!rawStr.contains(str)) {
          fail('[${s.name}] Couldn\'t find "$str" in \n$rawStr');
        }
      }

      for (final String str in s.notExpected) {
        if (rawStr.contains(str)) {
          fail('[${s.name}] Didn\'t expect "$str" in \n$rawStr');
        }
      }
    }
  });

  test('RecordUpsertSubmitValidations', () async {
    final TestApp app = await newTestApp();
    addTearDown(app.cleanup);

    final Collection demo2Col = app.findCollectionByNameOrId('demo2');
    final Record demo2Rec = app.findRecordById(demo2Col, 'llvuca81nly1qls');

    final Collection usersCol = app.findCollectionByNameOrId('users');
    final Record userRec = app.findRecordById(usersCol, '4q1xlclmfloku33');

    final List<_ValCase> scenarios = <_ValCase>[
      (
        name: 'new base collection record with empty data',
        record: 'new:demo2Col',
        data: <String, Object?>{},
        managerAccess: false,
        expectedErrors: <String>['title'],
      ),
      (
        name: 'new base collection record with invalid data',
        record: 'new:demo2Col',
        data: <String, Object?>{'title': '', 'custom': 'abc', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789'},
        managerAccess: false,
        expectedErrors: <String>['title'],
      ),
      (
        name: 'new base collection record with valid data',
        record: 'new:demo2Col',
        data: <String, Object?>{'title': 'abc', 'custom': 'abc', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789'},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'existing base collection record with empty data',
        record: 'existing:demo2Rec',
        data: <String, Object?>{},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'existing base collection record with invalid data',
        record: 'existing:demo2Rec',
        data: <String, Object?>{'title': ''},
        managerAccess: false,
        expectedErrors: <String>['title'],
      ),
      (
        name: 'existing base collection record with valid data',
        record: 'existing:demo2Rec',
        data: <String, Object?>{'title': 'abc'},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'new auth collection record with empty data',
        record: 'new:usersCol',
        data: <String, Object?>{},
        managerAccess: false,
        expectedErrors: <String>['password', 'passwordConfirm'],
      ),
      (
        name: 'new auth collection record with invalid record and invalid form data (without manager access)',
        record: 'new:usersCol',
        data: <String, Object?>{'verified': true, 'emailVisibility': true, 'email': 'test@example.com', 'password': '456', 'passwordConfirm': '789', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: false,
        expectedErrors: <String>['verified', 'passwordConfirm'],
      ),
      (
        name: 'new auth collection record with invalid record and valid form data (without manager access)',
        record: 'new:usersCol',
        data: <String, Object?>{'verified': false, 'emailVisibility': true, 'email': 'test@example.com', 'password': '456', 'passwordConfirm': '456', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: false,
        expectedErrors: <String>['password', 'username'],
      ),
      (
        name: 'new auth collection record with invalid record and invalid form data (with manager access)',
        record: 'new:usersCol',
        data: <String, Object?>{'verified': true, 'emailVisibility': true, 'email': 'test@example.com', 'password': '456', 'passwordConfirm': '789', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: true,
        expectedErrors: <String>['passwordConfirm'],
      ),
      (
        name: 'new auth collection record with invalid record and valid form data (with manager access)',
        record: 'new:usersCol',
        data: <String, Object?>{'verified': true, 'emailVisibility': true, 'email': 'test@example.com', 'password': '456', 'passwordConfirm': '456', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: true,
        expectedErrors: <String>['password', 'username'],
      ),
      (
        name: 'new auth collection record with valid data',
        record: 'new:usersCol',
        data: <String, Object?>{'emailVisibility': true, 'email': 'test_new@example.com', 'password': '1234567890', 'passwordConfirm': '1234567890', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'new auth collection record with valid data and duplicated email',
        record: 'new:usersCol',
        data: <String, Object?>{'email': 'test@example.com', 'password': '1234567890', 'passwordConfirm': '1234567890', 'tokenKey': 'aa', 'custom': 'abc', 'oldPassword': '123'},
        managerAccess: false,
        expectedErrors: <String>['email'],
      ),
      (
        name: 'existing auth collection record with empty data',
        record: 'existing:userRec',
        data: <String, Object?>{},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'existing auth collection record with invalid record data and invalid form data (without manager access)',
        record: 'existing:userRec',
        data: <String, Object?>{'verified': true, 'email': 'test_new@example.com', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc'},
        managerAccess: false,
        expectedErrors: <String>['verified', 'email', 'oldPassword', 'passwordConfirm'],
      ),
      (
        name: 'existing auth collection record with invalid record data and valid form data (without manager access)',
        record: 'existing:userRec',
        data: <String, Object?>{'oldPassword': '1234567890', 'password': '12345678901', 'passwordConfirm': '12345678901', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc'},
        managerAccess: false,
        expectedErrors: <String>['username'],
      ),
      (
        name: 'existing auth collection record with invalid record data and invalid form data (with manager access)',
        record: 'existing:userRec',
        data: <String, Object?>{'verified': true, 'email': 'test_new@example.com', 'oldPassword': '123', 'password': '456', 'passwordConfirm': '789', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc'},
        managerAccess: true,
        expectedErrors: <String>['passwordConfirm'],
      ),
      (
        name: 'existing auth collection record with invalid record data and valid form data (with manager access)',
        record: 'existing:userRec',
        data: <String, Object?>{'verified': true, 'email': 'test_new@example.com', 'oldPassword': '1234567890', 'password': '12345678901', 'passwordConfirm': '12345678901', 'username': '!invalid', 'tokenKey': 'aa', 'custom': 'abc'},
        managerAccess: true,
        expectedErrors: <String>['username'],
      ),
      (
        name: 'existing auth collection record with base valid data',
        record: 'existing:userRec',
        data: <String, Object?>{'name': 'test'},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
      (
        name: 'existing auth collection record with valid password and invalid oldPassword data',
        record: 'existing:userRec',
        data: <String, Object?>{'name': 'test', 'oldPassword': 'invalid', 'password': '1234567890', 'passwordConfirm': '1234567890'},
        managerAccess: false,
        expectedErrors: <String>['oldPassword'],
      ),
      (
        name: 'existing auth collection record with valid password data',
        record: 'existing:userRec',
        data: <String, Object?>{'name': 'test', 'oldPassword': '1234567890', 'password': '0987654321', 'passwordConfirm': '0987654321'},
        managerAccess: false,
        expectedErrors: <String>[],
      ),
    ];

    for (final _ValCase s in scenarios) {
      // Go creates a new app for every scenario (the records above come from the first one)
      final TestApp testApp = await newTestApp();
      try {
        final Record record = switch (s.record) {
          'new:demo2Col' => newRecord(demo2Col),
          'new:usersCol' => newRecord(usersCol),
          'existing:demo2Rec' => demo2Rec,
          _ => userRec,
        };

        final RecordUpsert form = RecordUpsert(testApp, record.original());
        if (s.managerAccess) {
          form.grantManagerAccess();
        }
        form.load(s.data);

        Object? result;
        try {
          await form.submit();
        } on Object catch (err) {
          result = err;
        }

        testValidationErrors(result, s.expectedErrors);
      } finally {
        await testApp.cleanup();
      }
    }
  });

  test('RecordUpsertSubmitFailure', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Collection col = testApp.findCollectionByNameOrId('demo1');

    Record record = testApp.findRecordById(col, 'imy661ixudk5izi');

    final filesystem.File file = filesystem.newFileFromBytes('test'.codeUnits, 'test.txt');

    final RecordUpsert form = RecordUpsert(testApp, record);
    form.load(<String, Object?>{'text': 'test_update', 'file_one': file, 'select_one': 'invalid'});

    int validateCalls = 0;
    testApp.onRecordValidate(<String>[col.name]).bindFunc((RecordEvent e) async {
      validateCalls++;
      return e.next();
    });

    Object? result;
    try {
      await form.submit();
    } on Object catch (err) {
      result = err;
    }

    if (result == null) {
      fail('Expected Submit error, got nil');
    }

    expect(validateCalls, 1);

    // refresh the record to ensure that the changes weren't persisted
    record = testApp.findRecordById(col, record.id);

    expect(record.getString('text'), isNot('test_update'), reason: 'Expected record.text to remain the same');
    expect(record.getString('select_one'), '', reason: 'Expected record.select_one to remain the same');
    expect(record.getString('file_one'), '', reason: 'Expected record.file_one to remain the same');

    _testFilesCount(testApp, record, 0);
  });

  test('RecordUpsertSubmitSuccess', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Collection col = testApp.findCollectionByNameOrId('demo1');

    Record record = testApp.findRecordById(col, 'imy661ixudk5izi');

    final filesystem.File file = filesystem.newFileFromBytes('test'.codeUnits, 'test.txt');

    final RecordUpsert form = RecordUpsert(testApp, record);
    form.load(<String, Object?>{'text': 'test_update', 'file_one': file, 'select_one': 'optionC'});

    int validateCalls = 0;
    testApp.onRecordValidate(<String>[col.name]).bindFunc((RecordEvent e) async {
      validateCalls++;
      return e.next();
    });

    await form.submit();

    expect(validateCalls, 1);

    // refresh the record to ensure that the changes were persisted
    record = testApp.findRecordById(col, record.id);

    expect(record.getString('text'), 'test_update');
    expect(record.getString('select_one'), 'optionC');
    expect(record.getString('file_one'), file.name);

    _testFilesCount(testApp, record, 2); // the file + attrs
  });

  group('RecordUpsertPasswordsSync', () {
    // Go runs all sub-tests on a single app; every one of them here has a fresh app,
    // which does not change what is checked (none of them depends on another one).
    Future<(TestApp, Collection)> setup() async {
      final TestApp testApp = await newTestApp();
      addTearDown(testApp.cleanup);
      return (testApp, testApp.findCollectionByNameOrId('users'));
    }

    test('new user without password', () async {
      final (TestApp testApp, Collection users) = await setup();
      final Record record = newRecord(users);

      final RecordUpsert form = RecordUpsert(testApp, record);

      Object? err;
      try {
        await form.submit();
      } on Object catch (e) {
        err = e;
      }

      testValidationErrors(err, <String>['password', 'passwordConfirm']);
    });

    test('new user with manual password', () async {
      final (TestApp testApp, Collection users) = await setup();
      final Record record = newRecord(users);

      final RecordUpsert form = RecordUpsert(testApp, record);

      record.setPassword('1234567890');

      await form.submit();
    });

    test('new user with random password', () async {
      final (TestApp testApp, Collection users) = await setup();
      final Record record = newRecord(users);

      final RecordUpsert form = RecordUpsert(testApp, record);

      record.setRandomPassword();

      await form.submit();
    });

    for (final (String name, void Function(Record) change, bool expectChange) in <(String, void Function(Record), bool)>[
      ('update user with no password change', (Record r) {}, false),
      ('update user with manual password change', (Record r) => r.setPassword('1234567890'), true),
      ('update user with random password change', (Record r) => r.setRandomPassword(), true),
    ]) {
      test(name, () async {
        final (TestApp testApp, Collection users) = await setup();
        final Record record = testApp.findAuthRecordByEmail(users, 'test@example.com');

        final String oldHash = record.getString('password:hash');

        final RecordUpsert form = RecordUpsert(testApp, record);

        change(record);

        await form.submit();

        final String newHash = record.getString('password:hash');
        if (expectChange) {
          if (newHash == '' || newHash == oldHash) fail('Expected password change');
        } else if (newHash == '' || newHash != oldHash) {
          fail('Expected no password change');
        }
      });
    }
  });
}

// -------------------------------------------------------------------

void _testFilesCount(TestApp app, Record record, int count) {
  final String storageDir = p.join(app.dataDir(), 'storage', record.collection().id, record.id);

  final Directory dir = Directory(storageDir);
  final List<FileSystemEntity> entries = dir.existsSync() ? dir.listSync() : <FileSystemEntity>[];
  expect(entries.length, count, reason: 'Expected $count entries, got ${entries.length}\n$entries');
}
