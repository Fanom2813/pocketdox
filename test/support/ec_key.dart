// Dart only: Go makes the P-256 key of the Apple client secret tests at run time (ecdsa.GenerateKey and
// x509.MarshalPKCS8PrivateKey). This helper does the same with the key tools of the library.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/acme/x509.dart' show encodeECPrivateKey;
import 'package:pocketdox/src/tools/security/jwt_keys.dart' show newECPrivateKey;

List<int> _der(int tag, List<int> body) {
  final int n = body.length;
  final List<int> len = n < 0x80 ? <int>[n] : (n < 0x100 ? <int>[0x81, n] : <int>[0x82, n >> 8, n & 0xff]);
  return <int>[tag, ...len, ...body];
}

/// A new random P-256 private key as a PKCS #8 "PRIVATE KEY" PEM.
String newPKCS8PrivateKeyPem() {
  final String sec1 = encodeECPrivateKey(newECPrivateKey());
  final Uint8List sec1Der = base64.decode(
    sec1.split('\n').where((String l) => l != '' && !l.startsWith('-----')).join(),
  );
  const List<int> ecPublicKeyOid = <int>[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01];
  const List<int> p256Oid = <int>[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07];
  final List<int> pkcs8 = _der(0x30, <int>[
    ..._der(0x02, <int>[0]),
    ..._der(0x30, <int>[..._der(0x06, ecPublicKeyOid), ..._der(0x06, p256Oid)]),
    ..._der(0x04, sec1Der),
  ]);
  final String text = base64.encode(pkcs8).replaceAllMapped(RegExp('.{1,64}'), (Match m) => '${m[0]}\n');
  return '-----BEGIN PRIVATE KEY-----\n$text-----END PRIVATE KEY-----\n';
}
