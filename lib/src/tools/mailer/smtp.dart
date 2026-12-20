// Ported from: tools/mailer/smtp.go
//
// Sent by the SmtpTransport of dox_mailer. Differences from Go (github.com/domodwyer/mailyak):
//  - no answer in 30 seconds is an error (Go waits without an end)
//  - HTML and text are a multipart/alternative, with the inline files in a
//    multipart/related (Go puts everything in a multipart/mixed)
//  - normal attachments have no Content-ID, so `cid:` links need an inline attachment
//  - a custom header replaces a standard header with the same name (Go sends both)
import 'dart:convert';

import 'package:dox_mailer/dox_mailer.dart' as dox;

import '../errors.dart';
import 'mailer.dart';

const String smtpAuthPlain = 'PLAIN';
const String smtpAuthLogin = 'LOGIN';

/// SMTPClient defines a SMTP mail client structure that implements [Mailer].
class SMTPClient extends HookedMailer {
  SMTPClient({
    this.host = '',
    this.port = 0,
    this.username = '',
    this.password = '',
    this.tls = false,
    this.authMethod = '',
    this.localName = '',
  });

  bool tls;
  int port;
  String host;
  String username;
  String password;

  /// SMTP auth method to use
  /// (if not explicitly set, defaults to "PLAIN")
  String authMethod;

  /// LocalName is optional domain name used for the EHLO/HELO exchange
  /// (if not explicitly set, defaults to "localhost").
  ///
  /// This is required only by some SMTP servers, such as Gmail SMTP-relay.
  String localName;

  bool get _hasAuth => username != '' || password != '';

  @override
  Future<void> deliver(Message m) async {
    final dox.Message message = await toDoxMessage(m, generateText: true);
    final dox.MimeBuilder mime = await mimeBuilderFor(message);
    if (tls) return _send(message, mime, dox.SmtpEncryption.tls);

    // STARTTLS is used when the server has it, like in Go
    try {
      await _send(message, mime, dox.SmtpEncryption.starttls);
    } on dox.MailException catch (e) {
      // this comes before the login, so nothing was sent
      if (!e.message.endsWith('does not support STARTTLS')) rethrow;
      if (_hasAuth) checkEncryption(ServerInfo(tls: false, name: host));
      await _send(message, mime, dox.SmtpEncryption.none);
    }
  }

  Future<void> _send(dox.Message message, dox.MimeBuilder mime, dox.SmtpEncryption encryption) => dox.SmtpTransport(
    host: host,
    port: port,
    username: _hasAuth ? username : null,
    password: _hasAuth ? password : null,
    encryption: encryption,
    auth: authMethod == smtpAuthLogin ? dox.SmtpAuth.login : dox.SmtpAuth.plain,
    localDomain: localName == '' ? 'localhost' : localName.replaceAll(RegExp('[\r\n]'), ''),
    mime: mime,
  ).send(message);
}

// -------------------------------------------------------------------
// AUTH LOGIN
// -------------------------------------------------------------------

/// ServerInfo records information about an SMTP server (Go's smtp.ServerInfo).
class ServerInfo {
  const ServerInfo({required this.name, required this.tls});

  /// SMTP server name
  final String name;

  /// using TLS, with valid certificate for Name
  final bool tls;
}

/// Must have TLS, or else localhost server.
/// Note: If TLS is not true, then we can't trust ANYTHING in ServerInfo.
/// In particular, it doesn't matter if the server advertises LOGIN auth.
/// That might just be the attacker saying
/// "it's ok, you can trust me with your password."
void checkEncryption(ServerInfo server) {
  if (!server.tls && !_isLocalhost(server.name)) throw const MessageException('unencrypted connection');
}

bool _isLocalhost(String name) => name == 'localhost' || name == '127.0.0.1' || name == '::1';

/// The LOGIN authentication mechanism. [SMTPClient] uses the one of Dox, which sends the
/// same; this is the Go API of it.
///
/// AUTH LOGIN is obsolete but some mail services like outlook requires it.
class SmtpLoginAuth {
  const SmtpLoginAuth({required this.username, required this.password});

  final String username;
  final String password;

  /// Start initializes an authentication with the server.
  (String, List<int>) start(ServerInfo server) {
    checkEncryption(server);
    return (smtpAuthLogin, const <int>[]);
  }

  /// Next "continues" the auth process by feeding the server with the requested data.
  List<int> next(List<int> fromServer, bool more) => !more
      ? const <int>[]
      : switch (utf8.decode(fromServer, allowMalformed: true).toLowerCase()) {
          'username:' => utf8.encode(username),
          'password:' => utf8.encode(password),
          _ => const <int>[],
        };
}
