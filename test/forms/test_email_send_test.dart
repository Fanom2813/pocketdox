// Ported from: forms/test_email_send_test.go
import 'package:pocketdox/src/forms/test_email_send.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' show ValidationErrors;
import 'package:test/test.dart';

import '../support/test_app.dart';

void main() {
  group('EmailSendValidateAndSubmit', () {
    final List<({String template, String email, String collection, List<String> expectedErrors})> scenarios =
        <({String template, String email, String collection, List<String> expectedErrors})>[
      (template: '', email: '', collection: '', expectedErrors: <String>['template', 'email']),
      (template: 'invalid', email: 'test@example.com', collection: '', expectedErrors: <String>['template']),
      (template: testTemplateVerification, email: 'invalid', collection: '', expectedErrors: <String>['email']),
      (
        template: testTemplateVerification,
        email: 'test@example.com',
        collection: 'invalid',
        expectedErrors: <String>['collection'],
      ),
      (
        template: testTemplateVerification,
        email: 'test@example.com',
        collection: 'demo1',
        expectedErrors: <String>['collection'],
      ),
      (template: testTemplateVerification, email: 'test@example.com', collection: 'users', expectedErrors: <String>[]),
      (template: testTemplatePasswordReset, email: 'test@example.com', collection: '', expectedErrors: <String>[]),
      (template: testTemplateEmailChange, email: 'test@example.com', collection: '', expectedErrors: <String>[]),
      (template: testTemplateOTP, email: 'test@example.com', collection: '', expectedErrors: <String>[]),
      (template: testTemplateAuthAlert, email: 'test@example.com', collection: '', expectedErrors: <String>[]),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final ({String template, String email, String collection, List<String> expectedErrors}) s = scenarios[i];

      test('${i}_${s.template}', () async {
        final TestApp app = await newTestApp();
        addTearDown(app.cleanup);

        final TestEmailSend form = TestEmailSend(app)
          ..email = s.email
          ..template = s.template
          ..collection = s.collection;

        Object? result;
        try {
          await form.submit();
        } on Object catch (err) {
          result = err;
        }

        // parse errors
        final ValidationErrors errs;
        if (result is ValidationErrors) {
          errs = result;
        } else if (result == null) {
          errs = ValidationErrors();
        } else {
          fail('Failed to parse errors $result');
        }

        // check errors
        if (errs.length > s.expectedErrors.length) {
          fail('Expected error keys ${s.expectedErrors}, got $errs');
        }
        for (final String k in s.expectedErrors) {
          if (!errs.containsKey(k)) {
            fail('Missing expected error key "$k" in $errs');
          }
        }

        final int expectedEmails = s.expectedErrors.isNotEmpty ? 0 : 1;

        expect(
          app.testMailer.totalSend(),
          expectedEmails,
          reason: 'Expected $expectedEmails email(s) to be sent, got ${app.testMailer.totalSend()}',
        );

        if (s.expectedErrors.isNotEmpty) return;

        final String expectedContent = switch (s.template) {
          testTemplatePasswordReset => 'Reset password',
          testTemplateEmailChange => 'Confirm new email',
          testTemplateVerification => 'Verify',
          testTemplateOTP => 'one-time password',
          testTemplateAuthAlert => 'from a new location',
          _ => '__UNKNOWN_TEMPLATE__',
        };

        final String html = app.testMailer.lastMessage().html;
        expect(html.contains(expectedContent), isTrue, reason: 'Expected the email to contains "$expectedContent", got\n$html');
      });
    }
  });
}
