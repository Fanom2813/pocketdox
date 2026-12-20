// Dart only: port of the ozzo-validation `is` rules that PocketBase uses, and
// of their github.com/asaskevich/govalidator checks.
//
// The Go patterns for emails and URLs run in linear time. In Dart they would
// backtrack for minutes on a crafted value, so they are written by hand here.

import 'dart:typed_data';

import '../netip.dart';
import '../types/json_raw.dart';
import 'errors.dart';
import 'rules.dart' hide Match;

const ValidationError errEmail = ValidationError(
  'validation_is_email',
  'must be a valid email address',
);
const ValidationError errURL = ValidationError(
  'validation_is_url',
  'must be a valid URL',
);
const ValidationError errHexColor = ValidationError(
  'validation_is_hex_color',
  'must be a valid hexadecimal color code',
);
const ValidationError errJSON = ValidationError(
  'validation_is_json',
  'must be in valid JSON format',
);
const ValidationError errDomain = ValidationError(
  'validation_is_domain',
  'must be a valid domain',
);
const ValidationError errHost = ValidationError(
  'validation_is_host',
  'must be a valid IP address or DNS name',
);

const StringRule emailFormat = StringRule(isEmail, errEmail);
const StringRule url = StringRule(isURL, errURL);
const StringRule hexColor = StringRule(isHexColor, errHexColor);
const StringRule json = StringRule(isValidJson, errJSON);
const StringRule domain = StringRule(isDomain, errDomain);
const StringRule host = StringRule(isHost, errHost);

bool isHexColor(String s) => _hexColor.hasMatch(s);
final RegExp _hexColor = RegExp(r'^#?([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$');

// the space before "xn--" is in the Go pattern too
bool isDomain(String s) => s.length <= 255 && _domain.hasMatch(s);
final RegExp _domain = RegExp(
  r'^(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-zA-Z]{1,63}| xn--[a-z0-9]{1,59})$',
);

bool isHost(String s) => isIP(s) || isDNSName(s);

bool isDNSName(String s) =>
    s.isNotEmpty &&
    s.replaceAll('.', '').length <= 255 &&
    !isIP(s) &&
    _dnsName.hasMatch(s);
final RegExp _dnsName = RegExp(
  r'^[a-zA-Z0-9_][a-zA-Z0-9_-]{0,62}(?:\.[a-zA-Z0-9_][a-zA-Z0-9_-]{0,62})*[._]?$',
);

// Email
// -------------------------------------------------------------------

bool _isAlpha(int c) => c >= 0x61 && c <= 0x7A || c >= 0x41 && c <= 0x5A;
bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// The not ASCII characters that are allowed in an email.
bool _isEmailUcs(int c) =>
    c >= 0xA0 && c <= 0xD7FF ||
    c >= 0xF900 && c <= 0xFDCF ||
    c >= 0xFDF0 && c <= 0xFFEF;

bool isEmail(String s) {
  // an "@" is not allowed in the domain
  final int at = s.lastIndexOf('@');
  return at > 0 && _isEmailLocal(s, at) && _isEmailDomain(s, at + 1);
}

bool _isEmailLocal(String s, int end) {
  if (s.codeUnitAt(0) == 0x22) return _isQuotedLocal(s, end);
  bool dot = true; // no empty parts
  for (int i = 0; i < end; i++) {
    final int c = s.codeUnitAt(i);
    if (c == 0x2E) {
      if (dot) return false;
      dot = true;
      continue;
    }
    dot = false;
    if (_isAlpha(c) || _isDigit(c) || _isEmailUcs(c)) continue;
    if (c > 0x7E || !r"!#$%&'*+-/=?^_`{|}~".contains(s[i])) return false;
  }
  return !dot;
}

/// Go's pattern repeats the opening quote before each character:
/// `("(space)?char)*(space)?"`. So `"a"@` is valid and `"ab"@` is not.
bool _isQuotedLocal(String s, int end) {
  bool isSpace(int i) =>
      i < end && (s.codeUnitAt(i) == 0x20 || s.codeUnitAt(i) == 0x09);

  // the position after the optional white space, that can have one line break
  int skipSpace(int start) {
    int i = start;
    while (isSpace(i)) {
      i++;
    }
    if (isSpace(i + 2) &&
        s.codeUnitAt(i) == 0x0D &&
        s.codeUnitAt(i + 1) == 0x0A) {
      i += 2;
      while (isSpace(i)) {
        i++;
      }
    }
    return i;
  }

  bool isQuote(int i) => i < end && s.codeUnitAt(i) == 0x22;

  int i = 0;
  while (true) {
    final int quote = skipSpace(i);
    if (!isQuote(quote)) return false;
    if (quote + 1 == end) return true;
    if (quote > i) return false; // only the last quote can have a space before
    i = skipSpace(quote + 1);
    if (i >= end) return false;
    final int c = s.codeUnitAt(i++);
    if (c == 0x28) {
      // Go has "(" here, where a backslash was meant: it can take the next
      // character with it. Only one way can lead to the next quote.
      final int next = skipSpace(i);
      final bool alone =
          isQuote(next) && (next > i || !isQuote(skipSpace(i + 1)));
      if (alone) continue;
      if (i >= end) return false;
      final int taken = s.codeUnitAt(i++);
      if (taken < 0x01 || taken == 0x0A || taken > 0x7F) return false;
    } else if (!(c >= 0x01 && c <= 0x08 ||
        c == 0x0B ||
        c == 0x0C ||
        c >= 0x0E && c <= 0x1F ||
        c == 0x21 ||
        c >= 0x23 && c <= 0x7F && c != 0x5C ||
        _isEmailUcs(c))) {
      return false;
    }
  }
}

bool _isEmailDomain(String s, int start) {
  int end = s.length;
  if (end > start && s.codeUnitAt(end - 1) == 0x2E) end--;
  if (end <= start) return false;
  final int dot = s.lastIndexOf('.', end - 1);
  if (dot <= start) return false;

  bool isPart(int from, int to, {required bool tld}) {
    if (from >= to) return false;
    bool edge(int c) => _isAlpha(c) || _isEmailUcs(c) || !tld && _isDigit(c);
    if (!edge(s.codeUnitAt(from)) || !edge(s.codeUnitAt(to - 1))) return false;
    for (int i = from; i < to; i++) {
      final int c = s.codeUnitAt(i);
      if (_isAlpha(c) ||
          _isDigit(c) ||
          _isEmailUcs(c) ||
          c == 0x2D ||
          c == 0x5F ||
          c == 0x7E ||
          c == 0x2E && !tld) {
        continue;
      }
      return false;
    }
    return true;
  }

  return isPart(start, dot, tld: false) && isPart(dot + 1, end, tld: true);
}

// URL
// -------------------------------------------------------------------

final RegExp _urlSchema = RegExp(r'(?:ftp|tcp|udp|wss?|https?)://');
final RegExp _urlIP = RegExp(
  r'(?:[1-9]\d?|1\d\d|2[01]\d|22[0-3]|24\d|25[0-5])(?:\.(?:\d{1,2}|1\d\d|2[0-4]\d|25[0-5])){2}\.(?:[0-9]\d?|1\d\d|2[0-4]\d|25[0-5])(?![^.:/?#])',
);

bool _isGoSpace(int c) => c == 0x20 || c >= 0x09 && c <= 0x0D && c != 0x0B;

bool isURL(String s) {
  if (s.length <= 3 && s.runes.every((int r) => r < 0x80) ||
      s.length > 4166 ||
      s.runes.length >= 2083 ||
      s.startsWith('.')) {
    return false;
  }
  if (!_isGoURL(
    s.contains(':') && !s.contains('://') ? 'http://$s' : s,
  )) {
    return false;
  }

  // the host starts at the start, after the schema, or after a "user@"
  final Match? schema = _urlSchema.matchAsPrefix(s);
  final Uint8List starts = Uint8List(s.length + 1);
  starts[0] = 1;
  if (schema != null) starts[schema.end] = 1;
  int firstText = 0; // the text before the "@" has no spaces
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (_isGoSpace(c)) {
      firstText = -1;
      break;
    }
    if (c == 0x40 && i > firstText) starts[i + 1] = 1;
  }

  for (int i = 0; i < s.length; i++) {
    if (starts[i] == 0) continue;
    final int c = s.codeUnitAt(i);
    if (_isDigit(c)) {
      final Match? ip = _urlIP.matchAsPrefix(s, i);
      if (ip != null && _isURLTail(s, ip.end)) return true;
    } else if (c == 0x5B) {
      final int close = s.indexOf(']', i);
      if (close > 0 &&
          _isURLv6(s.substring(i + 1, close)) &&
          _isURLTail(s, close + 1)) {
        return true;
      }
    }
  }
  return _matchURLHost(s, starts);
}

bool _isURLv6(String s) {
  final int zone = s.indexOf('%');
  if (zone < 0) return s.contains(':') && isIP(s);
  return _zoned.hasMatch(s);
}

final RegExp _zoned = RegExp(r'^fe80:(?::[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]+$');
final RegExp _tail = RegExp(r'\.?(?::\d{1,5})?(?:[/?#][^\t\n\f\r ]*)?$');

bool _isURLTail(String s, int at) => _tail.matchAsPrefix(s, at) != null;

/// The host part of the pattern as a state machine. Every state is one bit, so
/// each character is looked at once.
///
/// host = (A | S)? B ("." letters)? then "."? (":" port)? path?
/// - A = alnum [alnum-_]* alnum ([-.] alnum+)*
/// - S = "www." | alnum ([-_.]? alnum)* alnum "." alnum+
/// - B = letters and digits with at most 2 dashes between them
bool _matchURLHost(String s, Uint8List starts) {
  const int start = 1 << 0;
  const int a1 = 1 << 1, a2 = 1 << 2, a3 = 1 << 3, a4 = 1 << 4;
  const int w1 = 1 << 5, w2 = 1 << 6, w3 = 1 << 7, w4 = 1 << 8;
  const int g1 = 1 << 9, g2 = 1 << 10, g3 = 1 << 11, g4 = 1 << 12;
  const int g5 = 1 << 13;
  const int b0 = 1 << 14, b1 = 1 << 15, b2 = 1 << 16, b3 = 1 << 17;
  const int t0 = 1 << 18, t1 = 1 << 19;
  const int dot = 1 << 20, port0 = 1 << 21, path = 1 << 27;
  // port1..port5 are 1 << 22 .. 1 << 26
  const int ports = 0x1F << 22;
  const int hostEnd = b1 | t1;
  const int accept = hostEnd | dot | ports | path;

  int state = 0;
  for (int i = 0; i < s.length; i++) {
    if (starts[i] != 0) state |= start;
    if (state == 0) continue;
    if (state & start != 0) state |= b0;
    // the prefix is complete, B follows
    if (state & (a2 | a4 | w4 | g5) != 0) state |= b0;

    final int c = s.codeUnitAt(i);
    final bool alpha = _isAlpha(c);
    final bool digit = _isDigit(c);
    final bool alnum = alpha || digit;
    final bool wide = c >= 0xA1 && (c < 0xD800 || c > 0xDFFF);
    int next = 0;
    if (alnum) {
      if (state & start != 0) next |= a1 | g1;
      if (state & a1 != 0) next |= a1 | a2;
      if (state & (a3 | a4) != 0) next |= a4;
      if (state & g1 != 0) next |= g1 | g2;
      if (state & g3 != 0) next |= g1;
      if (state & (g4 | g5) != 0) next |= g5;
      if (c == 0x77) {
        if (state & start != 0) next |= w1;
        if (state & w1 != 0) next |= w2;
        if (state & w2 != 0) next |= w3;
      }
    } else if (c == 0x2D || c == 0x5F) {
      if (state & a1 != 0) next |= a1;
    }
    if (c == 0x2D || c == 0x2E) {
      if (state & (a2 | a4) != 0) next |= a3;
    }
    if (c == 0x2D || c == 0x2E || c == 0x5F) {
      if (state & g1 != 0) next |= g3;
    }
    if (c == 0x2E) {
      if (state & w3 != 0) next |= w4;
      if (state & g2 != 0) next |= g4;
      if (state & b1 != 0) next |= t0;
      if (state & hostEnd != 0) next |= dot;
    }
    if (alnum || wide) {
      if (state & (b0 | b1 | b2 | b3) != 0) next |= b1;
    } else if (c == 0x2D) {
      if (state & b1 != 0) next |= b2;
      if (state & b2 != 0) next |= b3;
    }
    if ((alpha || wide) && state & (t0 | t1) != 0) next |= t1;
    if (c == 0x3A && state & (hostEnd | dot) != 0) next |= port0;
    // port0 -> port1 -> ... -> port5
    if (digit) next |= (state & (port0 | (0xF << 22))) << 1;
    if ((c == 0x2F || c == 0x3F || c == 0x23) &&
        state & (hostEnd | dot | ports) != 0) {
      next |= path;
    }
    if (state & path != 0 && !_isGoSpace(c)) next |= path;
    state = next;
  }
  return state & accept != 0;
}

/// Whether Go's `url.Parse` accepts [s] and govalidator the host and path.
bool _isGoURL(String s) {
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c < 0x20 || c == 0x7F) return false;
  }
  final int hash = s.indexOf('#');
  if (hash >= 0 && !_validEscapes(s.substring(hash + 1))) return false;
  String rest = hash >= 0 ? s.substring(0, hash) : s;
  bool hasScheme = false;
  final Match? scheme = _scheme.matchAsPrefix(rest);
  if (scheme != null) {
    hasScheme = true;
    rest = rest.substring(scheme.end);
  } else if (rest.startsWith(':')) {
    return false;
  }
  final int query = rest.indexOf('?');
  if (query >= 0) rest = rest.substring(0, query);
  if (!rest.startsWith('/')) {
    if (hasScheme) return true; // opaque: the host and path are empty
    final int slash = rest.indexOf('/');
    final String first = slash < 0 ? rest : rest.substring(0, slash);
    if (first.contains(':')) return false;
  }
  String host = '';
  if (rest.startsWith('//') && (hasScheme || !rest.startsWith('///'))) {
    final int slash = rest.indexOf('/', 2);
    String authority = slash < 0 ? rest.substring(2) : rest.substring(2, slash);
    rest = slash < 0 ? '' : rest.substring(slash);
    final int at = authority.lastIndexOf('@');
    if (at >= 0) {
      final String user = authority.substring(0, at);
      if (!_userinfo.hasMatch(user) || !_validEscapes(user)) return false;
      authority = authority.substring(at + 1);
    }
    if (authority.startsWith('[')) {
      final int close = authority.lastIndexOf(']');
      if (close < 0 || !_port.hasMatch(authority.substring(close + 1))) {
        return false;
      }
    } else {
      final int colon = authority.lastIndexOf(':');
      if (colon >= 0 && !_port.hasMatch(authority.substring(colon))) {
        return false;
      }
      if (_badHost.hasMatch(authority)) return false;
      // only the not ASCII bytes can be escaped in a host
      for (final Match m in _percent.allMatches(authority)) {
        final int? v = int.tryParse(m[1]!, radix: 16);
        if (m[1]!.length != 2 || v == null || v < 0x80) return false;
      }
    }
    host = authority;
  }
  if (!_validEscapes(rest)) return false;
  if (host.startsWith('.')) return false;
  return host.isNotEmpty || rest.isEmpty || rest.contains('.');
}

final RegExp _scheme = RegExp(r'[a-zA-Z][a-zA-Z0-9+.-]*:');
final RegExp _userinfo = RegExp(r"^[A-Za-z0-9\-._:~!$&'()*+,;=%@]*$");
final RegExp _port = RegExp(r'^(?::\d*)?$');
final RegExp _badHost = RegExp(r'[ \\^`{|}]');
final RegExp _percent = RegExp('%(.{0,2})');
final RegExp _badEscape = RegExp('%(?![0-9a-fA-F]{2})');

bool _validEscapes(String s) => !s.contains('%') || !_badEscape.hasMatch(s);
