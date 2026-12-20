// Ported from: mails/record_test.go
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/template/escape.dart' show goHtmlEscape;
import 'package:test/test.dart';

import '../support/test_app.dart';

/// Go: html.EscapeString
String _escape(String s) => goHtmlEscape(s);

void main() {
  test('SendRecordAuthAlert', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    const String info = '<p>test_info</p>';

    final Record user = testApp.findFirstRecordByData('users', 'email', 'test@example.com');

    // to test that it is escaped
    user.set('name', '<p>${user.getString('name')}</p>');

    await sendRecordAuthAlert(testApp, user, info);

    expect(testApp.testMailer.totalSend(), 1, reason: 'Expected one email to be sent');

    final List<String> expectedParts = <String>[
      '${_escape(user.getString('name'))}{RECORD:tokenKey}', // public and private record placeholder checks
      'login to your ${testApp.settings().meta.appName} account from a new location',
      'If this was you',
      "If this wasn't you",
      _escape(info),
    ];
    for (final String part in expectedParts) {
      final String html = testApp.testMailer.lastMessage().html;
      expect(html.contains(part), isTrue, reason: "Couldn't find $part \nin\n $html");
    }
  });

  test('SendRecordPasswordReset', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Record user = testApp.findFirstRecordByData('users', 'email', 'test@example.com');

    // to test that it is escaped
    user.set('name', '<p>${user.getString('name')}</p>');

    await sendRecordPasswordReset(testApp, user);

    expect(testApp.testMailer.totalSend(), 1, reason: 'Expected one email to be sent');

    final List<String> expectedParts = <String>[
      '${_escape(user.getString('name'))}{RECORD:tokenKey}', // the record name as {RECORD:name}
      'http://localhost:8090/_/#/auth/confirm-password-reset/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.',
    ];
    for (final String part in expectedParts) {
      final String html = testApp.testMailer.lastMessage().html;
      expect(html.contains(part), isTrue, reason: "Couldn't find $part \nin\n $html");
    }
  });

  test('SendRecordVerification', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Record user = testApp.findFirstRecordByData('users', 'email', 'test@example.com');

    // to test that it is escaped
    user.set('name', '<p>${user.getString('name')}</p>');

    await sendRecordVerification(testApp, user);

    expect(testApp.testMailer.totalSend(), 1, reason: 'Expected one email to be sent');

    final List<String> expectedParts = <String>[
      '${_escape(user.getString('name'))}{RECORD:tokenKey}', // the record name as {RECORD:name}
      'http://localhost:8090/_/#/auth/confirm-verification/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.',
    ];
    for (final String part in expectedParts) {
      final String html = testApp.testMailer.lastMessage().html;
      expect(html.contains(part), isTrue, reason: "Couldn't find $part \nin\n $html");
    }
  });

  test('SendRecordChangeEmail', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Record user = testApp.findFirstRecordByData('users', 'email', 'test@example.com');

    // to test that it is escaped
    user.set('name', '<p>${user.getString('name')}</p>');

    await sendRecordChangeEmail(testApp, user, 'new_test@example.com');

    expect(testApp.testMailer.totalSend(), 1, reason: 'Expected one email to be sent');

    final List<String> expectedParts = <String>[
      '${_escape(user.getString('name'))}{RECORD:tokenKey}', // the record name as {RECORD:name}
      'http://localhost:8090/_/#/auth/confirm-email-change/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.',
    ];
    for (final String part in expectedParts) {
      final String html = testApp.testMailer.lastMessage().html;
      expect(html.contains(part), isTrue, reason: "Couldn't find $part \nin\n $html");
    }
  });

  test('SendRecordOTP', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    final Record user = testApp.findFirstRecordByData('users', 'email', 'test@example.com');

    // to test that it is escaped
    user.set('name', '<p>${user.getString('name')}</p>');

    await sendRecordOTP(testApp, user, 'test_otp_id', 'test_otp_code');

    expect(testApp.testMailer.totalSend(), 1, reason: 'Expected one email to be sent');

    final List<String> expectedParts = <String>[
      '${_escape(user.getString('name'))}{RECORD:tokenKey}', // the record name as {RECORD:name}
      'one-time password',
      'test_otp_code',
    ];
    for (final String part in expectedParts) {
      final String html = testApp.testMailer.lastMessage().html;
      expect(html.contains(part), isTrue, reason: "Couldn't find $part \nin\n $html");
    }
  });

}
