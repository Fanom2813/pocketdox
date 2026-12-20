// No upstream file: the RSA, ECDSA and Ed25519 parts of golang-jwt and Go's crypto
// that the OAuth2 providers (jwk.go) and the Apple client secret form need.
// They run only when a provider returns an id_token, not on every request.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

import 'crypto.dart';
import 'jwt.dart';
import 'random.dart';

const JWTException _invalidSignature = JWTException(
  '${JWTException.signatureInvalid}: signature is invalid',
);

/// The big endian number in [bytes].
BigInt bigIntFromBytes(List<int> bytes) {
  if (bytes.isEmpty) return BigInt.zero;
  final StringBuffer hex = StringBuffer();
  for (final int b in bytes) {
    hex.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return BigInt.parse(hex.toString(), radix: 16);
}

/// [value] as [length] big endian bytes.
Uint8List bigIntToBytes(BigInt value, int length) {
  final String hex = value.toRadixString(16).padLeft(length * 2, '0');
  final Uint8List out = Uint8List(length);
  for (int i = 0; i < length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// A public key that can verify a token signature.
sealed class JWTPublicKey {
  const JWTPublicKey();

  /// Throws a [JWTException] when [signature] is not a signature of [signed]
  /// made with [alg] and this key.
  void verify(String alg, Uint8List signed, Uint8List signature);
}

/// An RSA public key (RS256, RS384, RS512, PS256, PS384 and PS512).
class RSAPublicKey extends JWTPublicKey {
  const RSAPublicKey(this.n, this.e);

  final BigInt n;
  final BigInt e;

  // DER prefixes of the PKCS #1 v1.5 digest info
  static const Map<String, String> _prefixes = <String, String>{
    '256': '3031300d060960864801650304020105000420',
    '384': '3041300d060960864801650304020205000430',
    '512': '3051300d060960864801650304020305000440',
  };

  @override
  void verify(String alg, Uint8List signed, Uint8List signature) {
    final bool pss = alg.startsWith('PS');
    if (!pss && !alg.startsWith('RS')) {
      throw const JWTException(
        '${JWTException.signatureInvalid}: key is of invalid type',
      );
    }
    final int bits = n.bitLength;
    if (bits < 1024) {
      throw JWTException(
        '${JWTException.signatureInvalid}: crypto/rsa: $bits-bit keys are insecure',
      );
    }
    if (n.isEven || e < BigInt.two || e.isEven || e.bitLength > 31) {
      throw const JWTException(
        '${JWTException.signatureInvalid}: crypto/rsa: invalid public key',
      );
    }
    final int size = (bits + 7) ~/ 8;
    final BigInt s = bigIntFromBytes(signature);
    if (signature.length != size || s >= n) throw _invalidSignature;

    final String hashBits = alg.substring(2);
    final c.Hash hash = switch (hashBits) {
      '256' => c.sha256,
      '384' => c.sha384,
      _ => c.sha512,
    };
    final Uint8List digest = Uint8List.fromList(hash.convert(signed).bytes);
    final Uint8List em = bigIntToBytes(s.modPow(e, n), size);

    final bool ok = pss
        ? _verifyPss(hash, digest, em, bits - 1)
        : _verifyPkcs1(_prefixes[hashBits]!, digest, em);
    if (!ok) throw _invalidSignature;
  }

  static bool _verifyPkcs1(String prefix, Uint8List digest, Uint8List em) {
    final int tail = prefix.length ~/ 2 + digest.length;
    if (em.length < tail + 11) return false;
    final Uint8List want = Uint8List(em.length)
      ..fillRange(0, em.length, 0xff)
      ..[0] = 0
      ..[1] = 1
      ..[em.length - tail - 1] = 0;
    for (int i = 0; i < prefix.length ~/ 2; i++) {
      want[em.length - tail + i] = int.parse(
        prefix.substring(i * 2, i * 2 + 2),
        radix: 16,
      );
    }
    want.setAll(em.length - digest.length, digest);
    return equalBytes(em, want);
  }

  // RFC 8017 9.1.2, with the salt length read from the signature
  static bool _verifyPss(c.Hash hash, Uint8List digest, Uint8List em, int bits) {
    final int size = (bits + 7) ~/ 8, h = digest.length;
    Uint8List m = em;
    if (size < em.length) {
      if (em[0] != 0) return false;
      m = Uint8List.sublistView(em, 1);
    }
    if (size < h + 2 || m.last != 0xbc) return false;
    final int dbSize = size - h - 1;
    final Uint8List db = Uint8List.fromList(m.sublist(0, dbSize));
    final Uint8List want = m.sublist(dbSize, dbSize + h);
    final int topMask = 0xff >> (8 * size - bits);
    if (db[0] & ~topMask & 0xff != 0) return false;
    for (int i = 0, counter = 0; i < dbSize; counter++) {
      final List<int> mask = hash.convert(<int>[
        ...want,
        counter >> 24 & 0xff,
        counter >> 16 & 0xff,
        counter >> 8 & 0xff,
        counter & 0xff,
      ]).bytes;
      for (int j = 0; j < mask.length && i < dbSize; j++, i++) {
        db[i] ^= mask[j];
      }
    }
    db[0] &= topMask;
    final int one = db.indexOf(1);
    if (one < 0) return false;
    for (int i = 0; i < one; i++) {
      if (db[i] != 0) return false;
    }
    final List<int> got = hash.convert(<int>[
      ...Uint8List(8),
      ...digest,
      ...db.sublist(one + 1),
    ]).bytes;
    return equalBytes(Uint8List.fromList(got), want);
  }
}

/// An Ed25519 public key (EdDSA).
class Ed25519PublicKey extends JWTPublicKey {
  const Ed25519PublicKey(this.bytes);

  /// The 32 bytes of the key.
  final Uint8List bytes;

  @override
  void verify(String alg, Uint8List signed, Uint8List signature) {
    if (alg != 'EdDSA') {
      throw const JWTException(
        '${JWTException.signatureInvalid}: key is of invalid type',
      );
    }
    if (!ed25519Verify(bytes, signed, signature)) {
      throw const JWTException(
        '${JWTException.signatureInvalid}: ed25519: verification error',
      );
    }
  }
}

final BigInt _p = (BigInt.one << 255) - BigInt.from(19);
final BigInt _l =
    (BigInt.one << 252) +
    BigInt.parse('27742317777372353535851937790883648493');
final BigInt _d =
    (BigInt.from(-121665) * BigInt.from(121666).modInverse(_p)) % _p;
final BigInt _sqrtM1 = BigInt.two.modPow((_p - BigInt.one) >> 2, _p);

BigInt _le(List<int> bytes) => bigIntFromBytes(bytes.reversed.toList());

/// A point of the twisted Edwards curve in extended coordinates (RFC 8032).
typedef _Ed = (BigInt x, BigInt y, BigInt z, BigInt t);

_Ed _edAdd(_Ed a, _Ed b) {
  final BigInt aa = (a.$2 - a.$1) * (b.$2 - b.$1) % _p;
  final BigInt bb = (a.$2 + a.$1) * (b.$2 + b.$1) % _p;
  final BigInt cc = BigInt.two * a.$4 * b.$4 % _p * _d % _p;
  final BigInt dd = BigInt.two * a.$3 * b.$3 % _p;
  final BigInt e = bb - aa, f = dd - cc, g = dd + cc, h = bb + aa;
  return (e * f % _p, g * h % _p, f * g % _p, e * h % _p);
}

_Ed _edMul(BigInt k, _Ed point) {
  _Ed sum = (BigInt.zero, BigInt.one, BigInt.one, BigInt.zero);
  for (int i = k.bitLength - 1; i >= 0; i--) {
    sum = _edAdd(sum, sum);
    if ((k >> i).isOdd) sum = _edAdd(sum, point);
  }
  return sum;
}

_Ed? _edDecode(Uint8List bytes) {
  final BigInt raw = _le(bytes);
  final bool odd = bytes[31] & 0x80 != 0;
  final BigInt y = (raw & ((BigInt.one << 255) - BigInt.one)) % _p;
  final BigInt y2 = y * y % _p;
  final BigInt x2 =
      (y2 - BigInt.one) * (_d * y2 + BigInt.one).modInverse(_p) % _p;
  BigInt x = x2.modPow((_p + BigInt.from(3)) >> 3, _p);
  if ((x * x - x2) % _p != BigInt.zero) x = x * _sqrtM1 % _p;
  if ((x * x - x2) % _p != BigInt.zero) return null;
  if (x.isOdd != odd) x = (_p - x) % _p;
  return (x, y, BigInt.one, x * y % _p);
}

/// Go's `ed25519.Verify`.
bool ed25519Verify(Uint8List key, Uint8List message, Uint8List signature) {
  if (key.length != 32 || signature.length != 64) return false;
  final Uint8List r = Uint8List.sublistView(signature, 0, 32);
  final BigInt s = _le(Uint8List.sublistView(signature, 32));
  if (s >= _l) return false;
  final _Ed? a = _edDecode(key);
  if (a == null) return false;
  final BigInt k =
      _le(c.sha512.convert(<int>[...r, ...key, ...message]).bytes) % _l;
  final _Ed base = _edDecode(
    Uint8List(32)
      ..fillRange(0, 32, 0x66)
      ..[0] = 0x58,
  )!;
  final _Ed minusA = ((_p - a.$1) % _p, a.$2, a.$3, (_p - a.$4) % _p);
  final _Ed got = _edAdd(_edMul(s, base), _edMul(k, minusA));
  final BigInt zi = got.$3.modInverse(_p);
  final Uint8List encoded = bigIntToBytes(got.$2 * zi % _p, 32);
  final Uint8List out = Uint8List.fromList(encoded.reversed.toList());
  if ((got.$1 * zi % _p).isOdd) out[31] |= 0x80;
  return equalBytes(out, r);
}

// ---------------------------------------------------------------------------
// ES256 signing
// ---------------------------------------------------------------------------

final BigInt _q = BigInt.parse(
  'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
  radix: 16,
);
final BigInt _n = BigInt.parse(
  'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
  radix: 16,
);
final BigInt _gx = BigInt.parse(
  '6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296',
  radix: 16,
);
final BigInt _gy = BigInt.parse(
  '4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5',
  radix: 16,
);

/// A point of P-256 in Jacobian coordinates. z = 0 is the point at infinity.
typedef _Ec = (BigInt x, BigInt y, BigInt z);

_Ec _ecDouble(_Ec p) {
  final (BigInt x, BigInt y, BigInt z) = p;
  if (z == BigInt.zero) return p;
  final BigInt zz = z * z % _q, yy = y * y % _q;
  final BigInt b = x * yy % _q;
  final BigInt a = BigInt.from(3) * (x - zz) * (x + zz) % _q;
  final BigInt x3 = (a * a - BigInt.from(8) * b) % _q;
  final BigInt y3 =
      (a * (BigInt.from(4) * b - x3) - BigInt.from(8) * yy * yy) % _q;
  return (x3, y3, BigInt.two * y * z % _q);
}

_Ec _ecAdd(_Ec p, _Ec o) {
  if (p.$3 == BigInt.zero) return o;
  if (o.$3 == BigInt.zero) return p;
  final BigInt z1 = p.$3 * p.$3 % _q, z2 = o.$3 * o.$3 % _q;
  final BigInt u1 = p.$1 * z2 % _q, u2 = o.$1 * z1 % _q;
  final BigInt s1 = p.$2 * z2 * o.$3 % _q, s2 = o.$2 * z1 * p.$3 % _q;
  final BigInt h = (u2 - u1) % _q, r = (s2 - s1) % _q;
  if (h == BigInt.zero) {
    return r == BigInt.zero
        ? _ecDouble(p)
        : (BigInt.one, BigInt.one, BigInt.zero);
  }
  final BigInt hh = h * h % _q, hhh = h * hh % _q, v = u1 * hh % _q;
  final BigInt x3 = (r * r - hhh - BigInt.two * v) % _q;
  return (x3, (r * (v - x3) - s1 * hhh) % _q, h * p.$3 * o.$3 % _q);
}

/// The affine `k * G`.
(BigInt, BigInt) _ecMul(BigInt k) {
  final _Ec g = (_gx, _gy, BigInt.one);
  _Ec sum = (BigInt.one, BigInt.one, BigInt.zero);
  // the fixed 256 rounds with an add in every one keep the length of k hidden
  for (int i = 255; i >= 0; i--) {
    sum = _ecDouble(sum);
    final _Ec added = _ecAdd(sum, g);
    if ((k >> i).isOdd) sum = added;
  }
  final BigInt zi = sum.$3.modInverse(_q);
  final BigInt zi2 = zi * zi % _q;
  return (sum.$1 * zi2 % _q, sum.$2 * zi2 % _q * zi % _q);
}

/// Go's `jwt.ParseECPrivateKeyFromPEM` for P-256 keys: the private number of a
/// PEM encoded SEC 1 or PKCS #8 key.
BigInt parseECPrivateKeyFromPEM(String pem) {
  final RegExpMatch? m = RegExp(
    r'-----BEGIN ([^-\r\n]*)-----([\s\S]*?)-----END \1-----',
  ).firstMatch(pem);
  Uint8List? der;
  if (m != null) {
    try {
      der = base64.decode(m[2]!.replaceAll(RegExp(r'\s'), ''));
    } on FormatException {
      der = null;
    }
  }
  if (der == null) {
    throw const JWTException(
      'invalid key: Key must be a PEM encoded PKCS1 or PKCS8 private key',
    );
  }
  try {
    return _ecKeyFromDer(der);
  } on RangeError {
    throw const JWTException('asn1: syntax error: data truncated');
  }
}

const JWTException _notEcKey = JWTException(
  'key is not a valid ECDSA private key',
);

BigInt _ecKeyFromDer(Uint8List der) {
  List<(int, Uint8List)> seq = derChildren(der);
  if (seq.length != 1 || seq.first.$1 != 0x30) throw _notEcKey;
  seq = derChildren(seq.first.$2);
  // PKCS #8: version, SEQUENCE { algorithm, curve }, OCTET STRING { SEC 1 key }
  if (seq.length > 2 && seq[1].$1 == 0x30 && seq[2].$1 == 0x04) {
    final List<(int, Uint8List)> algorithm = derChildren(seq[1].$2);
    if (algorithm.length != 2 || !_isOid(algorithm[0], _ecOid)) {
      throw _notEcKey;
    }
    if (!_isOid(algorithm[1], _p256Oid)) {
      throw const JWTException('key is invalid'); // ES256 needs P-256
    }
    return _ecKeyFromDer(seq[2].$2);
  }
  // SEC 1: version, OCTET STRING { private number }, [0] curve, [1] public key
  if (seq.length < 2 || seq[1].$1 != 0x04) throw _notEcKey;
  for (final (int tag, Uint8List body) in seq.skip(2)) {
    if (tag == 0xa0 && !_isOid(derChildren(body).single, _p256Oid)) {
      throw const JWTException('key is invalid');
    }
  }
  final BigInt d = bigIntFromBytes(seq[1].$2);
  if (d == BigInt.zero || d >= _n) {
    throw const JWTException('x509: invalid elliptic curve private key value');
  }
  return d;
}

const List<int> _ecOid = <int>[0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01];
const List<int> _p256Oid = <int>[
  0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, //
];

bool _isOid((int, Uint8List) item, List<int> oid) {
  if (item.$1 != 0x06 || item.$2.length != oid.length) return false;
  for (int i = 0; i < oid.length; i++) {
    if (item.$2[i] != oid[i]) return false;
  }
  return true;
}

/// The tag and content of each item in [der].
List<(int, Uint8List)> derChildren(Uint8List der) {
  final List<(int, Uint8List)> out = <(int, Uint8List)>[];
  for (int i = 0; i < der.length;) {
    final int tag = der[i++];
    int length = der[i++];
    if (length >= 0x80) {
      int n = length & 0x7f;
      if (n > 4) throw RangeError('asn1 length');
      for (length = 0; n > 0; n--) {
        length = length << 8 | der[i++];
      }
    }
    out.add((tag, Uint8List.sublistView(der, i, i + length)));
    i += length;
  }
  return out;
}

/// Signs [header] and [claims] with ES256 (Go's `SigningMethodES256`).
/// `alg` and `typ` are added to the header.
String signES256(
  Map<String, dynamic> header,
  Map<String, dynamic> claims,
  BigInt privateKey,
) {
  final String input =
      '${encodeJWTPart(<String, dynamic>{'alg': 'ES256', ...header, 'typ': 'JWT'})}'
      '.${encodeJWTPart(claims)}';
  final (BigInt r, BigInt s) = signECDSA(ascii.encode(input), privateKey);
  return '$input.${rawUrlEncode(<int>[...bigIntToBytes(r, 32), ...bigIntToBytes(s, 32)])}';
}

/// A random number from 1 to n-1.
BigInt newECPrivateKey() {
  while (true) {
    BigInt k = BigInt.zero;
    for (int i = 0; i < 8; i++) {
      k = k << 32 | BigInt.from(randomNumber(0x100000000));
    }
    if (k != BigInt.zero && k < _n) return k;
  }
}

/// The x and y of the public key, 32 bytes each.
(Uint8List, Uint8List) ecPublicKey(BigInt privateKey) {
  final (BigInt x, BigInt y) = _ecMul(privateKey);
  return (bigIntToBytes(x, 32), bigIntToBytes(y, 32));
}

/// The P-256 signature of the SHA-256 of [data].
(BigInt, BigInt) signECDSA(List<int> data, BigInt privateKey) {
  final BigInt z = bigIntFromBytes(c.sha256.convert(data).bytes);
  while (true) {
    final BigInt k = newECPrivateKey();
    final BigInt r = _ecMul(k).$1 % _n;
    if (r == BigInt.zero) continue;
    final BigInt s = k.modInverse(_n) * (z + r * privateKey) % _n;
    if (s != BigInt.zero) return (r, s);
  }
}
