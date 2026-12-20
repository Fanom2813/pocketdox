// No upstream file: the parts of Go's crypto/x509 that a certificate request needs, with basic_utils. Only P-256 keys.
import 'dart:convert';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';

import '../security/jwt_keys.dart';

final ECDomainParameters _p256 = ECDomainParameters('prime256v1');

List<int> _point(BigInt key) {
  final (Uint8List x, Uint8List y) = ecPublicKey(key);
  return <int>[4, ...x, ...y];
}

String _request(Map<String, String> subject, List<String> names, BigInt key) => X509Utils.generateEccCsrPem(
  subject,
  ECPrivateKey(key, _p256),
  ECPublicKey(_p256.curve.decodePoint(_point(key)), _p256),
  san: names,
);

/// The key like in Go's x509.MarshalECPrivateKey, as PEM.
///
/// (CryptoUtils.encodeEcPrivateKeyToPem leaves out zero bytes at the start of the key, and then Dox refuses the file)
String encodeECPrivateKey(BigInt key) {
  // everything but the key and its point is the same for each P-256 key (RFC 5915)
  final String der = base64.encode(<int>[
    ...<int>[0x30, 0x77, 0x02, 0x01, 0x01, 0x04, 0x20],
    ...bigIntToBytes(key, 32),
    ...<int>[0xa0, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0xa1, 0x44, 0x03, 0x42, 0x00],
    ..._point(key),
  ]);
  return <String>[
    X509Utils.BEGIN_EC_PRIVATE_KEY,
    ...StringUtils.chunk(der, 64),
    X509Utils.END_EC_PRIVATE_KEY,
    '',
  ].join('\n');
}

/// A PKCS #10 request for a certificate of [names], as DER.
Uint8List createCertificateRequest(List<String> names, BigInt key) =>
    CryptoUtils.getBytesFromPEMString(_request(const <String, String>{}, names, key));

/// A certificate that no browser trusts, as PEM.
String createSelfSignedCertificate(List<String> names, BigInt key, {int days = 30}) {
  final String certificate = X509Utils.generateSelfSignedCertificate(
    ECPrivateKey(key, _p256),
    _request(const <String, String>{'CN': 'PocketBase self-signed'}, names, key),
    days,
    sans: names,
    serialNumber: '${newECPrivateKey() >> 128}',
    notBefore: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
  );
  return '${certificate.replaceAll('\r', '')}\n';
}

/// What the server must know about its certificate.
class CertificateInfo {
  CertificateInfo._(this.notBefore, this.notAfter, this.names, this.selfSigned, this._publicKey);

  final DateTime notBefore;
  final DateTime notAfter;
  final Set<String> names;
  final bool selfSigned;

  /// Hexadecimal, it ends with the point.
  final String _publicKey;

  /// Whether the certificate belongs to [key].
  bool matches(BigInt key) =>
      _publicKey.endsWith(_point(key).map((int b) => b.toRadixString(16).padLeft(2, '0')).join());

  /// Reads the first certificate of [pem]. Throws a [FormatException] when there is none.
  factory CertificateInfo.parse(String pem) {
    // (basic_utils reads only a text with one certificate)
    final String? first = RegExp('${X509Utils.BEGIN_CERT}[^-]*${X509Utils.END_CERT}').stringMatch(pem);
    if (first == null) throw const FormatException('no certificate');
    try {
      final TbsCertificate c = X509Utils.x509CertificateFromPem(first).tbsCertificate!;
      return CertificateInfo._(
        c.validity.notBefore,
        c.validity.notAfter,
        <String>{...?c.extensions?.subjectAlternativNames},
        '${c.issuer}' == '${c.subject}',
        c.subjectPublicKeyInfo.bytes!.toLowerCase(),
      );
    } on Object {
      // (a bad certificate gives all kinds of errors there)
      throw const FormatException('invalid certificate');
    }
  }
}
