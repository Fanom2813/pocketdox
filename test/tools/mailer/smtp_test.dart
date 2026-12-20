// Ported from: tools/mailer/smtp_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/mailer/smtp.dart';
import 'package:test/test.dart';

void main() {
  group('LoginAuthStart', () {
    final SmtpLoginAuth auth = SmtpLoginAuth(username: 'test', password: '123456');

    final List<(String, ServerInfo, bool)> scenarios = <(String, ServerInfo, bool)>[
      ('localhost without tls', ServerInfo(tls: false, name: 'localhost'), false),
      ('localhost with tls', ServerInfo(tls: true, name: 'localhost'), false),
      ('127.0.0.1 without tls', ServerInfo(tls: false, name: '127.0.0.1'), false),
      ('127.0.0.1 with tls', ServerInfo(tls: false, name: '127.0.0.1'), false),
      ('::1 without tls', ServerInfo(tls: false, name: '::1'), false),
      ('::1 with tls', ServerInfo(tls: false, name: '::1'), false),
      ('non-localhost without tls', ServerInfo(tls: false, name: 'example.com'), true),
      ('non-localhost with tls', ServerInfo(tls: true, name: 'example.com'), false),
    ];

    for (final (String name, ServerInfo serverInfo, bool expectError) in scenarios) {
      test(name, () {
        String method = '';
        List<int> resp = <int>[];
        bool hasErr = false;
        try {
          (method, resp) = auth.start(serverInfo);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          return;
        }

        expect(resp, isEmpty, reason: 'Expected empty data response, got $resp');
        expect(method, 'LOGIN');
      });
    }
  });

  test('LoginAuthNext', () {
    final SmtpLoginAuth auth = SmtpLoginAuth(username: 'test', password: '123456');

    {
      // example|false
      expect(auth.next(utf8.encode('example:'), false), isEmpty, reason: '[example|false] Expected empty part');

      // example|true
      expect(auth.next(utf8.encode('example:'), true), isEmpty, reason: '[example|true] Expected empty part');
    }

    // ---------------------------------------------------------------

    {
      // username:|false
      expect(auth.next(utf8.encode('username:'), false), isEmpty, reason: '[username|false] Expected empty part');

      // username:|true
      expect(utf8.decode(auth.next(utf8.encode('username:'), true)), auth.username, reason: '[username|true]');

      // uSeRnAmE:|true
      expect(utf8.decode(auth.next(utf8.encode('uSeRnAmE:'), true)), auth.username, reason: '[uSeRnAmE|true]');
    }

    // ---------------------------------------------------------------

    {
      // password:|false
      expect(auth.next(utf8.encode('password:'), false), isEmpty, reason: '[password|false] Expected empty part');

      // password:|true
      expect(utf8.decode(auth.next(utf8.encode('password:'), true)), auth.password, reason: '[password|true]');

      // pAsSwOrD:|true
      expect(utf8.decode(auth.next(utf8.encode('pAsSwOrD:'), true)), auth.password, reason: '[pAsSwOrD|true]');
    }
  });
}
