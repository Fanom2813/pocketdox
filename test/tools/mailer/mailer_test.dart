// Ported from: tools/mailer/mailer_test.go
// Ported from: tools/mailer/smtp_test.go
//
// Dox writes the addresses, logs in and finds the types of files, so Go's tests of these helpers have nothing to call.
// This tests the same with a real connection.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dox_mailer/dox_mailer.dart' as dox;
import 'package:pocketdox/src/tools/mailer/mailer.dart';
import 'package:test/test.dart';

void main() {
  late ServerSocket server;
  final List<String> lines = <String>[];

  setUp(() async {
    lines.clear();
    server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    server.listen((Socket s) {
      bool data = false;
      int login = 0;
      void answer(String text) => s.write('$text\r\n');
      answer('220 hi');
      s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((String l) {
        lines.add(l);
        if (data) {
          if (l == '.') {
            data = false;
            answer('250 ok');
          }
        } else if (login > 0) {
          answer(--login == 1 ? '334 UGFzc3dvcmQ6' : '235 ok');
        } else if (l.startsWith('EHLO')) {
          answer('250-hi\r\n250 AUTH PLAIN LOGIN');
        } else if (l == 'AUTH LOGIN') {
          login = 2;
          answer('334 VXNlcm5hbWU6');
        } else if (l == 'DATA') {
          data = true;
          answer('354 go');
        } else {
          answer(l == 'QUIT' ? '221 bye' : (l.startsWith('AUTH') ? '235 ok' : '250 ok'));
        }
      });
    });
  });
  tearDown(() => server.close());

  Message message() => Message(
    from: const Address('from@example.com'),
    to: <Address>[const Address('test1@example.com', 'John Doe'), const Address('test2@example.com')],
    html: '<p>Hi <b>you</b></p>',
  );

  test('SMTPClient', () async {
    final SMTPClient client = SMTPClient(host: '127.0.0.1', port: server.port, localName: 'my.host');
    client.onSend().bindFunc((SendEvent e) {
      e.message.subject = 'from a hook\r\nX-Evil: 1';
      return e.next();
    });
    await client.send(
      message()
        ..bcc = <Address>[const Address('hidden@example.com')]
        ..replyTo = <Address>[const Address('reply@example.com')]
        ..attachments = <String, Stream<List<int>>>{
          // (large enough to remain after the signature sniffing, and in more parts)
          'a.txt': Stream<List<int>>.fromIterable(<List<int>>[
            utf8.encode('#!/bin/node\n'),
            utf8.encode('a' * 10000),
          ]),
        },
    );
    expect(lines, contains('EHLO my.host'));
    expect(lines, isNot(contains(startsWith('AUTH'))));
    expect(lines.where((String l) => l.startsWith('RCPT')), hasLength(3));
    expect(lines, contains('To: John Doe <test1@example.com>, test2@example.com'));
    expect(lines, contains('Reply-To: reply@example.com'));
    expect(lines, contains('Subject: from a hookX-Evil: 1'));
    expect(lines, isNot(contains(startsWith('Bcc'))));
    expect(lines, contains('Hi you'), reason: 'the text that is made from the HTML');
    expect(lines, contains(startsWith('Content-Type: text/javascript')));
  });

  group('login', () {
    for (final (String method, String host, bool expectError) in <(String, String, bool)>[
      (smtpAuthPlain, '127.0.0.1', false),
      ('', 'localhost', false),
      (smtpAuthLogin, '127.0.0.1', false),
      (smtpAuthLogin, 'localhost', false),
      // (the same server, but not with the name of this computer: no password without TLS)
      (smtpAuthPlain, '0.0.0.0', true),
      (smtpAuthLogin, '0.0.0.0', true),
    ]) {
      test('$method at $host', () async {
        final Future<void> sent = SMTPClient(
          host: host,
          port: server.port,
          username: 'test',
          password: '123456',
          authMethod: method,
        ).send(message());
        if (expectError) {
          await expectLater(sent, throwsA(predicate((Object? e) => '$e' == 'unencrypted connection')));
          expect(lines, isNot(contains(startsWith('AUTH'))));
          return;
        }
        await sent;
        String b64(String s) => base64.encode(utf8.encode(s));
        expect(
          lines,
          method == smtpAuthLogin
              ? containsAllInOrder(<String>['AUTH LOGIN', b64('test'), b64('123456')])
              : contains('AUTH PLAIN ${b64('\u0000test\u0000123456')}'),
        );
      });
    }
  });

  test('DoxMailer', () async {
    final dox.ArrayTransport box = dox.ArrayTransport();
    await DoxMailer(box).send(
      message()
        ..tags = <String>['welcome']
        ..metadata = <String, String>{'user': '5'},
    );
    final dox.Message m = box.messages.single;
    expect(m.text, 'Hi you');
    expect(m.tags, <String>['welcome']);
    expect(m.metadata, <String, String>{'user': '5'});
  });
}
