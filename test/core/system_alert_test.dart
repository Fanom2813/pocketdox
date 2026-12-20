// Ported from: core/system_alert_test.go
import 'dart:io';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/system_alert.dart';
import 'package:test/test.dart';

/// Go builds a plain BaseApp on a temp data dir (not the test app with the fixtures).
Future<BaseApp> _newBootstrappedApp(String prefix) async {
  final Directory testDataDir = Directory.systemTemp.createTempSync(prefix);
  final BaseApp testApp = BaseApp(BaseAppConfig(dataDir: testDataDir.path));
  addTearDown(() {
    testApp.clearBootstrap();
    testDataDir.deleteSync(recursive: true);
  });

  await testApp.bootstrap();
  await testApp.runAllMigrations();
  await _createTestSuperusers(testApp, 3);
  return testApp;
}

void main() {
  test('SendSystemAlert', () async {
    final BaseApp testApp = await _newBootstrappedApp(
      'sendSystemAlert_pb_data',
    );

    final Record superuser = testApp.findAuthRecordByEmail(
      collectionNameSuperusers,
      'test1@example.com',
    );

    int sendCalls = 0;
    testApp.onMailerSend().bindFunc((MailerEvent e) {
      sendCalls++;

      if (!e.message.subject.contains('test_subject')) {
        fail('Missing test_subject in Message.Subject:\n${e.message.subject}');
      }

      if (!e.message.html.contains('test_details')) {
        fail('Missing test_details in Message.HTML:\n${e.message.html}');
      }

      if (e.message.to.length != 1 ||
          e.message.to[0].address != 'test1@example.com') {
        fail('Expected To address test1@example.com, got ${e.message.to}');
      }
    });

    await sendSystemAlert(testApp, superuser, 'test_subject', 'test_details');

    if (sendCalls != 1) {
      fail('Expected 1 mail send call, got $sendCalls');
    }
  });

  test('SendSystemAlertToAllSuperusers', () async {
    final BaseApp testApp = await _newBootstrappedApp(
      'sendSystemAlertToAllSuperusers_pb_data',
    );

    int sendCalls = 0;
    testApp.onMailerSend().bindFunc((MailerEvent e) {
      sendCalls++;

      if (!e.message.subject.contains('test_subject')) {
        fail('Missing test_subject in Message.Subject:\n${e.message.subject}');
      }

      if (!e.message.html.contains('test_details')) {
        fail('Missing test_details in Message.HTML:\n${e.message.html}');
      }
    });

    await sendSystemAlertToAllSuperusers(
      testApp,
      'test_subject',
      'test_details',
    );

    if (sendCalls != 3) {
      fail('Expected 3 mail send calls, got $sendCalls');
    }
  });
}

Future<void> _createTestSuperusers(App app, int total) async {
  final Collection superusersCollection = app.findCollectionByNameOrId(
    collectionNameSuperusers,
  );

  for (int i = 0; i < total; i++) {
    final Record superuser = newRecord(superusersCollection);
    superuser.setEmail('test${i + 1}@example.com');
    superuser.setRandomPassword();

    await app.save(superuser);
  }
}
