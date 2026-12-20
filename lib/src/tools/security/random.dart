// Ported from: tools/security/random.go
import 'dart:math';
import 'dart:typed_data';

const String _defaultRandomAlphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

final Random _secure = Random.secure();
final Random _pseudo = Random();

/// Generates a cryptographically random string with the specified length.
///
/// The generated string matches `[A-Za-z0-9]+` and is transparent to URL-encoding.
String randomString(int length) =>
    randomStringWithAlphabet(length, _defaultRandomAlphabet);

/// Generates a cryptographically random string with the specified length and
/// characters set.
String randomStringWithAlphabet(int length, String alphabet) {
  if (alphabet.isEmpty) {
    throw ArgumentError('crypto/rand: argument to Int is <= 0');
  }
  final Uint8List out = Uint8List(length);
  for (int i = 0; i < length; i++) {
    out[i] = alphabet.codeUnitAt(randomNumber(alphabet.length));
  }
  return String.fromCharCodes(out);
}

int _word = 0;
int _left = 0;

/// A cryptographically random number from 0 up to, but not including, [max].
///
/// One call of the system random source serves four numbers up to 256. Bytes at
/// or above the last multiple of [max] are skipped, so there is no bias.
int randomNumber(int max) {
  if (max > 256) return _secure.nextInt(max);
  final int limit = 256 - 256 % max;
  while (true) {
    if (_left == 0) {
      _word = _secure.nextInt(0x100000000);
      _left = 4;
    }
    final int v = _word & 0xff;
    _word >>= 8;
    _left--;
    if (v < limit) return v % max;
  }
}

/// Generates a pseudorandom string with the specified length.
///
/// The generated string matches `[A-Za-z0-9]+` and is transparent to URL-encoding.
///
/// For a cryptographically random string use [randomString] instead.
String pseudorandomString(int length) =>
    pseudorandomStringWithAlphabet(length, _defaultRandomAlphabet);

/// Generates a pseudorandom string with the specified length and characters set.
///
/// For a cryptographically random string use [randomStringWithAlphabet] instead.
String pseudorandomStringWithAlphabet(int length, String alphabet) {
  final Uint8List out = Uint8List(length);
  for (int i = 0; i < length; i++) {
    out[i] = alphabet.codeUnitAt(_pseudo.nextInt(alphabet.length));
  }
  return String.fromCharCodes(out);
}
