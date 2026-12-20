// Dart only: Go's time.Parse and the date layouts of github.com/spf13/cast.

/// Same as `time.Parse`, as a UTC time with microseconds.
/// Returns null when [value] does not match the [layout].
DateTime? parseGoTime(String layout, String value) =>
    _parse(_layouts[layout] ?? _compile(layout), value, true);

/// Same as `cast.ToTime` of a string. Returns null when no layout matches.
DateTime? castStringToTime(String value) {
  if (value.isEmpty) return null;
  for (final (String layout, bool hasZone) in _castLayouts) {
    final DateTime? d = _parse(
      _layouts[layout] ??= _compile(layout),
      value,
      hasZone,
    );
    if (d != null) return d;
  }
  return null;
}

/// The layouts in the order that cast tries them, and whether the offset of
/// the value counts (it is ignored for the named time zones).
const List<(String, bool)> _castLayouts = <(String, bool)>[
  ('2006-01-02', false),
  ('2006-01-02T15:04:05Z07:00', true),
  ('2006-01-02T15:04:05', false),
  ('Mon, 02 Jan 2006 15:04:05 -0700', true),
  ('Mon, 02 Jan 2006 15:04:05 MST', false),
  ('02 Jan 06 15:04 -0700', true),
  ('02 Jan 06 15:04 MST', false),
  ('Monday, 02-Jan-06 15:04:05 MST', false),
  ('2006-01-02 15:04:05.999999999 -0700 MST', true),
  ('2006-01-02T15:04:05-0700', true),
  ('2006-01-02 15:04:05Z0700', true),
  ('2006-01-02 15:04:05', false),
  ('Mon Jan _2 15:04:05 2006', false),
  ('Mon Jan _2 15:04:05 MST 2006', false),
  ('Mon Jan 02 15:04:05 -0700 2006', true),
  ('2006-01-02 15:04:05Z07:00', true),
  ('02 Jan 2006', false),
  ('2006-01-02 15:04:05 -07:00', true),
  ('2006-01-02 15:04:05 -0700', true),
  // time only
  ('3:04PM', true),
  ('Jan _2 15:04:05', true),
  ('Jan _2 15:04:05.000', true),
  ('Jan _2 15:04:05.000000', true),
  ('Jan _2 15:04:05.000000000', true),
];

/// Holds the layouts of [_castLayouts] only, so it does not grow.
final Map<String, List<String>> _layouts = <String, List<String>>{};

/// Longest first, where one is the start of another.
const List<String> _tokens = <String>[
  '2006', '01', '02', '03', '04', '05', '06', '15', //
  'January', 'Jan', 'Monday', 'Mon', 'MST', 'PM', 'pm', '_2', //
  'Z07:00', 'Z0700', 'Z07', '-07:00', '-0700', '-07', //
  '1', '2', '3', '4', '5',
];

/// Splits a layout in parts: a literal has a space or a `'` in front of it.
List<String> _compile(String layout) {
  final List<String> parts = <String>[];
  final StringBuffer literal = StringBuffer();
  void flush() {
    if (literal.isEmpty) return;
    parts.add("'$literal");
    literal.clear();
  }

  int i = 0;
  outer:
  while (i < layout.length) {
    final int c = layout.codeUnitAt(i);
    if ((c == 0x2E || c == 0x2C) && i + 1 < layout.length) {
      final String digit = layout[i + 1];
      if (digit == '0' || digit == '9') {
        int j = i + 1;
        while (j < layout.length && layout[j] == digit) {
          j++;
        }
        if (j == layout.length || !_isDigit(layout.codeUnitAt(j))) {
          flush();
          parts.add('.${layout.substring(i + 1, j)}');
          i = j;
          continue;
        }
      }
    }
    for (final String t in _tokens) {
      if (layout.startsWith(t, i)) {
        flush();
        parts.add(t);
        i += t.length;
        continue outer;
      }
    }
    literal.writeCharCode(c);
    i++;
  }
  flush();
  return parts;
}

const List<String> _months = <String>[
  'january', 'february', 'march', 'april', 'may', 'june', 'july', //
  'august', 'september', 'october', 'november', 'december',
];
const List<String> _days = <String>[
  'sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', //
  'saturday',
];

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

int _skipSpaces(String s, int i) {
  while (i < s.length && s.codeUnitAt(i) == 0x20) {
    i++;
  }
  return i;
}

DateTime? _parse(List<String> layout, String s, bool useOffset) {
  int year = 0, month = 1, day = 1, hour = 0, minute = 0, second = 0;
  int micros = 0;
  int offset = 0; // minutes
  bool pm = false, hasPm = false;
  int i = 0;

  bool digitAt(int at) => at < s.length && _isDigit(s.codeUnitAt(at));

  // reads 1 or 2 digits, or -1
  int number(bool fixed) {
    if (!digitAt(i)) return -1;
    if (!digitAt(i + 1)) {
      if (fixed) return -1;
      return s.codeUnitAt(i++) - 0x30;
    }
    i += 2;
    return (s.codeUnitAt(i - 2) - 0x30) * 10 + s.codeUnitAt(i - 1) - 0x30;
  }

  // reads the digits after i as a fraction of a second
  void fraction(int digits) {
    int scale = 100000;
    for (int j = 0; j < digits; j++) {
      micros += (s.codeUnitAt(i + j) - 0x30) * scale;
      scale ~/= 10;
    }
    i += digits;
  }

  int name(List<String> names, bool short) {
    for (int n = 0; n < names.length; n++) {
      final int len = short ? 3 : names[n].length;
      if (i + len > s.length) continue;
      if (s.substring(i, i + len).toLowerCase() ==
          (short ? names[n].substring(0, 3) : names[n])) {
        i += len;
        return n;
      }
    }
    return -1;
  }

  for (int p = 0; p < layout.length; p++) {
    final String part = layout[p];
    switch (part.codeUnitAt(0)) {
      case 0x27: // a literal
        int j = 1;
        while (j < part.length) {
          if (part.codeUnitAt(j) == 0x20) {
            if (i < s.length && s.codeUnitAt(i) != 0x20) return null;
            j = _skipSpaces(part, j);
            i = _skipSpaces(s, i);
            continue;
          }
          if (i >= s.length || s.codeUnitAt(i) != part.codeUnitAt(j)) {
            return null;
          }
          i++;
          j++;
        }
        continue;
      case 0x2E: // a fraction
        final int digits = part.length - 1;
        if (part.codeUnitAt(1) == 0x30) {
          if (i >= s.length || s[i] != '.' && s[i] != ',') return null;
          i++;
          for (int j = 0; j < digits; j++) {
            if (!digitAt(i + j)) return null;
          }
          fraction(digits);
        } else if (i < s.length &&
            (s[i] == '.' || s[i] == ',') &&
            digitAt(i + 1)) {
          i++;
          int n = 0;
          while (digitAt(i + n)) {
            n++;
          }
          fraction(n);
        }
        continue;
    }
    switch (part) {
      case '2006':
        for (int j = 0; j < 4; j++) {
          if (!digitAt(i + j)) return null;
          year = year * 10 + s.codeUnitAt(i + j) - 0x30;
        }
        i += 4;
      case '06':
        year = number(true);
        if (year < 0) return null;
        year += year >= 69 ? 1900 : 2000;
      case '01' || '1':
        month = number(part == '01');
        if (month < 1 || month > 12) return null;
      case 'Jan' || 'January':
        month = name(_months, part == 'Jan') + 1;
        if (month == 0) return null;
      case 'Mon' || 'Monday':
        if (name(_days, part == 'Mon') < 0) return null;
      case '02' || '2' || '_2':
        if (part == '_2' && i < s.length && s[i] == ' ') i++;
        day = number(part == '02');
        if (day < 0) return null;
      case '15':
        hour = number(false);
        if (hour < 0 || hour > 23) return null;
      case '03' || '3':
        hour = number(part == '03');
        if (hour < 0 || hour > 12) return null;
      case '04' || '4':
        minute = number(part == '04');
        if (minute < 0 || minute > 59) return null;
      case '05' || '5':
        second = number(part == '05');
        if (second < 0 || second > 59) return null;
        // a fraction that is not in the layout
        if (i < s.length &&
            (s[i] == '.' || s[i] == ',') &&
            digitAt(i + 1) &&
            !(p + 1 < layout.length && layout[p + 1].startsWith('.'))) {
          i++;
          int n = 0;
          while (digitAt(i + n)) {
            n++;
          }
          fraction(n);
        }
      case 'PM' || 'pm':
        final String half = s.substring(i, i + 2 > s.length ? s.length : i + 2);
        if (half == part) {
          pm = true;
        } else if (half != (part == 'PM' ? 'AM' : 'am')) {
          return null;
        }
        hasPm = true;
        i += 2;
      case 'MST':
        final int n = _zoneLength(s, i);
        if (n == 0) return null;
        i += n;
      default: // the numeric offsets
        if (part.startsWith('Z') && i < s.length && s[i] == 'Z') {
          i++;
          offset = 0;
          continue;
        }
        if (i >= s.length || s[i] != '+' && s[i] != '-') return null;
        final int sign = s[i++] == '-' ? -1 : 1;
        final int h = number(true);
        if (h < 0 || h > 24) return null;
        int m = 0;
        if (!part.endsWith('07')) {
          if (part.endsWith(':00')) {
            if (i >= s.length || s[i] != ':') return null;
            i++;
          }
          m = number(true);
          if (m < 0 || m > 60) return null;
        }
        offset = sign * (h * 60 + m);
    }
  }
  if (i != s.length) return null;
  if (day < 1 || day > daysInMonth(year, month)) return null;
  if (hasPm) {
    if (pm && hour < 12) {
      hour += 12;
    } else if (!pm && hour == 12) {
      hour = 0;
    }
  }
  return DateTime.utc(
    year,
    month,
    day,
    hour,
    minute - (useOffset ? offset : 0),
    second,
    0,
    micros,
  );
}

/// The number of days of a month (1 to 12).
int daysInMonth(int year, int month) {
  if (month == 2) {
    return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28;
  }
  return month == 4 || month == 6 || month == 9 || month == 11 ? 30 : 31;
}

/// The length of a time zone abbreviation at [i], as Go accepts them, or 0.
int _zoneLength(String s, int i) {
  if (s.length - i < 3) return 0;
  if (s.startsWith('UTC', i)) return 3;
  if (s.startsWith('ChST', i) || s.startsWith('MeST', i)) return 4;
  if (s.startsWith('GMT', i)) {
    return 3 + _signedOffsetLength(s, i + 3);
  }
  if (s[i] == '+' || s[i] == '-') return _signedOffsetLength(s, i);
  int n = 0;
  while (n < 6 &&
      i + n < s.length &&
      s.codeUnitAt(i + n) >= 0x41 &&
      s.codeUnitAt(i + n) <= 0x5A) {
    n++;
  }
  return switch (n) {
    3 => 3,
    4 when s[i + 3] == 'T' || s.startsWith('WITA', i) => 4,
    5 when s[i + 4] == 'T' => 5,
    _ => 0,
  };
}

int _signedOffsetLength(String s, int i) {
  if (i >= s.length || s[i] != '+' && s[i] != '-') return 0;
  int n = 1;
  int value = 0;
  while (i + n < s.length && _isDigit(s.codeUnitAt(i + n))) {
    value = value * 10 + s.codeUnitAt(i + n) - 0x30;
    n++;
    if (value > 23) return 0;
  }
  return n == 1 ? 0 : n;
}
