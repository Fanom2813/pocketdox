# Mail

Mails work as in PocketBase: with the SMTP server of the settings, or else the `sendmail` program. The
[mailer of Dox](https://dartondox.dev/latest/digging-deeper/mail/) writes and sends them, so its other transports can be
used too.

## Send with a mail service

Replace the mailer in `onMailerSend`. This counts for all mails, also the ones for logins and password resets:

```js
// pb_hooks/mail.pb.js
onMailerSend((e) => {
    e.mailer = $mails.transport("resend", { apiKey: $os.getenv("RESEND_API_KEY") })
    return e.next()
})
```

```dart
final DoxMailer resend = DoxMailer(ResendTransport(apiKey: Platform.environment['RESEND_API_KEY']!));

app.onMailerSend().bindFunc((MailerEvent e) {
  e.mailer_ = resend;
  return e.next();
});
```

| Name in scripts | Options (`?` can be left out) |
| --- | --- |
| `resend` | `apiKey` |
| `ses` | `key`, `secret`, `region?`, `sessionToken?`, `configurationSet?` |
| `mailgun` | `apiKey`, `domain`, `region?` (`us` or `eu`) |
| `postmark` | `serverToken`, `messageStream?` |
| `azure` | `endpoint`, `accessKey` |
| `cloudflare` | `accountId`, `apiToken` |
| `smtp` | `host`, `port?`, `username?`, `password?`, `encryption?` (`starttls`, `tls`, `none`), `auth?` (`plain`, `login`, `xoauth2`), `localDomain?` |

In Dart every transport works, also `FailoverTransport`, `LogTransport` and your own. `DoxMailer` is in
`package:pocketdox/mailer.dart`, the transports are in `package:dox_mailer/dox_mailer.dart`.

A message also has `replyTo`, `tags` and `metadata`. The services use the last two for their reports.

## Mailables and notifications of Dox

`PocketTransport` sends what Dox sends like the mails of PocketBase, with its settings and hooks:

```dart
MailConfig mailConfig = MailConfig(
  defaultMailer: 'pocketbase',
  mailers: <String, Transport>{'pocketbase': PocketTransport()},
  from: const Address('hello@example.com', 'My app'),
);
```

It needs the app of PocketDox, so it does not work in a separate queue worker.
