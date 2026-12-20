// No upstream file: the parts of Go's crypto/x509 that a certificate request needs. Only P-256 keys.
import 'dart:convert';
import 'dart:typed_data';

import '../security/jwt_keys.dart';

const String _ecPublicKeyOid = '1.2.840.10045.2.1';
const String _p256Oid = '1.2.840.10045.3.1.7';
const String _ecdsaSha256Oid = '1.2.840.10045.4.3.2';
const String _extensionRequestOid = '1.2.840.113549.1.9.14';
const String _subjectAltNameOid = '2.5.29.17';
const String _commonNameOid = '2.5.4.3';

Uint8List _der(int tag, List<int> body) {
  final int n = body.length;
  return Uint8List.fromList(<int>[
    tag,
    if (n < 0x80) n else if (n < 0x100) ...<int>[0x81, n] else ...<int>[0x82, n >> 8, n & 0xff],
    ...body,
  ]);
}

Uint8List _seq(List<List<int>> items) => _der(0x30, items.expand((List<int> i) => i).toList());

Uint8List _bits(List<int> bytes) => _der(0x03, <int>[0, ...bytes]);

Uint8List _integer(BigInt n) {
  // (a number with the highest bit set would be negative)
  return _der(0x02, bigIntToBytes(n, n.bitLength ~/ 8 + 1));
}

Uint8List _oid(String id) {
  final List<int> parts = id.split('.').map(int.parse).toList();
  final List<int> out = <int>[parts[0] * 40 + parts[1]];
  for (int part in parts.skip(2)) {
    final List<int> digits = <int>[part & 0x7f];
    while ((part >>= 7) > 0) {
      digits.insert(0, part & 0x7f | 0x80);
    }
    out.addAll(digits);
  }
  return _der(0x06, out);
}

Uint8List _time(DateTime t) {
  final String s = t.toUtc().toIso8601String().replaceAll(RegExp('[-:T]'), '').substring(0, 14);
  return t.toUtc().year < 2050 ? _der(0x17, ascii.encode('${s.substring(2)}Z')) : _der(0x18, ascii.encode('${s}Z'));
}

List<int> _point(BigInt key) {
  final (Uint8List x, Uint8List y) = ecPublicKey(key);
  return <int>[4, ...x, ...y];
}

Uint8List _publicKeyInfo(BigInt key) => _seq(<List<int>>[
  _seq(<List<int>>[_oid(_ecPublicKeyOid), _oid(_p256Oid)]),
  _bits(_point(key)),
]);

/// The extension with the host names.
Uint8List _altNames(List<String> names) => _seq(<List<int>>[
  _oid(_subjectAltNameOid),
  _der(0x04, _seq(<List<int>>[for (final String n in names) _der(0x82, ascii.encode(n))])),
]);

Uint8List _signed(Uint8List info, BigInt key) {
  final (BigInt r, BigInt s) = signECDSA(info, key);
  return _seq(<List<int>>[
    info,
    _seq(<List<int>>[_oid(_ecdsaSha256Oid)]),
    _bits(_seq(<List<int>>[_integer(r), _integer(s)])),
  ]);
}

String _pem(String type, List<int> der) {
  final String text = base64.encode(der).replaceAllMapped(RegExp('.{1,64}'), (Match m) => '${m[0]}\n');
  return '-----BEGIN $type-----\n$text-----END $type-----\n';
}

/// The key like in Go's x509.MarshalECPrivateKey, as PEM.
String encodeECPrivateKey(BigInt key) => _pem(
  'EC PRIVATE KEY',
  _seq(<List<int>>[
    _integer(BigInt.one),
    _der(0x04, bigIntToBytes(key, 32)),
    _der(0xa0, _oid(_p256Oid)),
    _der(0xa1, _bits(_point(key))),
  ]),
);

/// A PKCS #10 request for a certificate of [names], as DER.
Uint8List createCertificateRequest(List<String> names, BigInt key) => _signed(
  _seq(<List<int>>[
    _integer(BigInt.zero),
    _seq(const <List<int>>[]),
    _publicKeyInfo(key),
    _der(
      0xa0,
      _seq(<List<int>>[
        _oid(_extensionRequestOid),
        _der(0x31, _seq(<List<int>>[_altNames(names)])),
      ]),
    ),
  ]),
  key,
);

/// A certificate that no browser trusts, as PEM.
String createSelfSignedCertificate(List<String> names, BigInt key, {Duration lifetime = const Duration(days: 30)}) {
  final DateTime now = DateTime.now();
  final Uint8List name = _seq(<List<int>>[
    _der(
      0x31,
      _seq(<List<int>>[_oid(_commonNameOid), _der(0x0c, utf8.encode('PocketBase self-signed'))]),
    ),
  ]);
  return _pem(
    'CERTIFICATE',
    _signed(
      _seq(<List<int>>[
        _der(0xa0, _integer(BigInt.two)),
        _integer(newECPrivateKey() >> 128),
        _seq(<List<int>>[_oid(_ecdsaSha256Oid)]),
        name,
        _seq(<List<int>>[_time(now.subtract(const Duration(hours: 1))), _time(now.add(lifetime))]),
        name,
        _publicKeyInfo(key),
        if (names.isNotEmpty)
          _der(
            0xa3,
            _seq(<List<int>>[_altNames(names)]),
          ),
      ]),
      key,
    ),
  );
}

/// What the server must know about its certificate.
class CertificateInfo {
  CertificateInfo._(this.notBefore, this.notAfter, this.names, this.selfSigned, this._publicKey);

  final DateTime notBefore;
  final DateTime notAfter;
  final Set<String> names;
  final bool selfSigned;
  final Uint8List _publicKey;

  /// Whether the certificate belongs to [key].
  bool matches(BigInt key) => _same(_publicKey, _bits(_point(key)).sublist(2));

  /// Reads the first certificate of [pem]. Throws a [FormatException] when there is none.
  factory CertificateInfo.parse(String pem) {
    final RegExpMatch? m = RegExp(
      r'-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----',
    ).firstMatch(pem);
    if (m == null) throw const FormatException('no certificate');
    try {
      final Uint8List der = base64.decode(m[1]!.replaceAll(RegExp(r'\s'), ''));
      List<(int, Uint8List)> info = derChildren(derChildren(derChildren(der).single.$2).first.$2);
      if (info.first.$1 == 0xa0) info = info.sublist(1); // the version
      // serial, signature, issuer, validity, subject, public key
      final List<(int, Uint8List)> validity = derChildren(info[3].$2);
      final Set<String> names = <String>{};
      for (final (int tag, Uint8List body) in info.skip(6)) {
        if (tag != 0xa3) continue;
        for (final (_, Uint8List extension) in derChildren(derChildren(body).single.$2)) {
          final List<(int, Uint8List)> parts = derChildren(extension);
          if (!_same(_der(0x06, parts.first.$2), _oid(_subjectAltNameOid))) continue;
          for (final (int kind, Uint8List name) in derChildren(derChildren(parts.last.$2).single.$2)) {
            if (kind == 0x82) names.add(ascii.decode(name));
          }
        }
      }
      return CertificateInfo._(
        _parseTime(validity[0]),
        _parseTime(validity[1]),
        names,
        _same(info[2].$2, info[4].$2),
        derChildren(info[5].$2)[1].$2,
      );
    } on RangeError {
      throw const FormatException('invalid certificate');
    } on StateError {
      throw const FormatException('invalid certificate');
    }
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

DateTime _parseTime((int, Uint8List) item) {
  String s = ascii.decode(item.$2);
  if (item.$1 == 0x17) s = '${int.parse(s.substring(0, 2)) < 50 ? '20' : '19'}$s';
  return DateTime.parse('${s.substring(0, 8)}T${s.substring(8)}');
}
