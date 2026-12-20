// Dart only: the certificates for automatic HTTPS. The TLS library of Dart checks them.
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/dox_core.dart' show TlsOptions;
import 'package:pocketdox/app/services/cert_manager.service.dart';
import 'package:pocketdox/src/tools/acme/x509.dart';
import 'package:pocketdox/src/tools/security/jwt_keys.dart';
import 'package:test/test.dart';

void main() {
  test('a self-signed certificate works for TLS and can be read again', () async {
    final BigInt key = newECPrivateKey();
    final String cert = createSelfSignedCertificate(<String>['a.example.com', 'b.example.com'], key);
    final String keyText = encodeECPrivateKey(key);
    expect(parseECPrivateKeyFromPEM(keyText), key);

    final CertificateInfo info = CertificateInfo.parse(cert);
    expect(info.names, <String>{'a.example.com', 'b.example.com'});
    expect(info.selfSigned, isTrue);
    expect(info.matches(key), isTrue);
    expect(info.matches(newECPrivateKey()), isFalse);
    expect(info.notAfter.difference(DateTime.now()).inDays, inInclusiveRange(29, 30));

    final SecurityContext server = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(cert))
      ..usePrivateKeyBytes(utf8.encode(keyText));
    final HttpServer s = await HttpServer.bindSecure('127.0.0.1', 0, server);
    addTearDown(() => s.close(force: true));
    s.listen((HttpRequest r) => r.response
      ..write('ok')
      ..close());
    final HttpClient client = HttpClient()..badCertificateCallback = (X509Certificate c, _, _) => c.pem.trim() == cert.trim();
    addTearDown(() => client.close(force: true));
    final HttpClientResponse res = await (await client.getUrl(Uri.parse('https://127.0.0.1:${s.port}/'))).close();
    expect(await utf8.decodeStream(res), 'ok');
  });

  test('Dox takes a key that starts with zeros', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pd_cert');
    addTearDown(() => dir.delete(recursive: true));
    final BigInt key = BigInt.one << 230;
    File('${dir.path}/c.pem').writeAsStringSync(createSelfSignedCertificate(<String>['a.example.com'], key));
    File('${dir.path}/k.pem').writeAsStringSync(encodeECPrivateKey(key));
    TlsOptions(certificatePath: '${dir.path}/c.pem', keyPath: '${dir.path}/k.pem').check();
  });

  test('CertificateInfo.parse reads the first one of a chain, with or without names', () {
    final BigInt key = newECPrivateKey();
    final String first = createSelfSignedCertificate(const <String>[], key);
    final String second = createSelfSignedCertificate(<String>['ca.example.com'], newECPrivateKey());
    final CertificateInfo info = CertificateInfo.parse('$first\n$second');
    expect(info.names, isEmpty);
    expect(info.matches(key), isTrue);
  });

  test('CertificateInfo.parse of something else', () {
    for (final String text in <String>['', '-----BEGIN CERTIFICATE-----\nMAA=\n-----END CERTIFICATE-----\n', '-----BEGIN CERTIFICATE-----\n!\n-----END CERTIFICATE-----\n']) {
      expect(() => CertificateInfo.parse(text), throwsFormatException);
    }
  });

  test('CertManager keeps a good certificate, replaces a broken one and redirects', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pd_cert');
    addTearDown(() => dir.delete(recursive: true));
    final CertManager m = CertManager(dir: '${dir.path}/c', names: <String>['x.example.com', 'localhost', '127.0.0.1', '']);
    addTearDown(m.close);
    expect(m.names, <String>['x.example.com']);
    expect(await m.prepare(), isFalse);
    final String first = File(m.certificatePath).readAsStringSync();
    await m.prepare();
    expect(File(m.certificatePath).readAsStringSync(), first);
    File(m.keyPath).writeAsStringSync(encodeECPrivateKey(newECPrivateKey()));
    await m.prepare();
    expect(File(m.certificatePath).readAsStringSync(), isNot(first));
    if (!Platform.isWindows) expect(FileStat.statSync('${dir.path}/c').mode & 511, 448);
  });
}
