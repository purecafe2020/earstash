import 'dart:convert';

/// Charset-aware decoding for feeds/transcripts.
///
/// Root cause of the v0.1.0 mojibake ("Isnâ€™t"): package:http's
/// `Response.body` decodes with the Content-Type charset and falls back
/// to latin1 when the server omits it — many podcast CDNs do. We decode
/// from raw bytes instead: BOM > XML declaration > HTTP charset > UTF-8
/// (latin1 only as last resort), then repair double-encoded UTF-8 that
/// some feeds ship pre-mangled.
class TextDecode {
  static String decodeBytes(List<int> bytes, {String? contentType}) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return repair(utf8.decode(bytes.sublist(3), allowMalformed: true));
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return repair(_utf16(bytes, littleEndian: true));
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return repair(_utf16(bytes, littleEndian: false));
    }
    // XML declaration encoding (ASCII-safe prefix).
    final head = latin1.decode(bytes.take(256).toList(), allowInvalid: true);
    final decl = RegExp(r'''<\?xml[^>]*encoding=["']([\w-]+)["']''',
            caseSensitive: false)
        .firstMatch(head)
        ?.group(1)
        ?.toLowerCase();
    final httpCharset = contentType == null
        ? null
        : RegExp(r'charset=([\w-]+)', caseSensitive: false)
            .firstMatch(contentType)
            ?.group(1)
            ?.toLowerCase();
    for (final cs in [decl, httpCharset]) {
      final s = _tryCharset(bytes, cs);
      if (s != null) return repair(s);
    }
    try {
      return repair(utf8.decode(bytes));
    } catch (_) {
      return repair(latin1.decode(bytes, allowInvalid: true));
    }
  }

  static String? _tryCharset(List<int> bytes, String? cs) {
    if (cs == null) return null;
    try {
      return switch (cs) {
        'utf-8' || 'utf8' => utf8.decode(bytes),
        'iso-8859-1' || 'latin1' || 'windows-1252' || 'cp1252' =>
          _cp1252(bytes),
        'us-ascii' || 'ascii' => ascii.decode(bytes),
        _ => null, // unknown (e.g. gbk): fall through to UTF-8 attempt
      };
    } catch (_) {
      // Declared charset lied (common: header says latin1, body is UTF-8).
      try {
        return utf8.decode(bytes);
      } catch (_) {
        return null;
      }
    }
  }

  static String _cp1252(List<int> bytes) {
    // windows-1252 0x80-0x9F printable mappings; rest == latin1.
    const extra = {
      0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E,
      0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021, 0x88: 0x02C6,
      0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152,
      0x8E: 0x017D, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C,
      0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014,
      0x98: 0x02DC, 0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A,
      0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
    };
    return String.fromCharCodes(
        bytes.map((b) => extra[b] ?? b));
  }

  static String _utf16(List<int> bytes, {required bool littleEndian}) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add(littleEndian
          ? bytes[i] | (bytes[i + 1] << 8)
          : (bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(units);
  }

  static final _mojibake = RegExp(r'[ÃâÂ][\u0080-\u00BF\u20AC-\u2122]|â€|ðŸ');

  /// Repair text that was UTF-8 decoded as latin1/cp1252 then re-encoded
  /// (double-encoded), e.g. "Isnâ€™t" -> "Isn't" (curly ’).
  /// Only accepts the repair if it strictly reduces mojibake markers,
  /// so legitimate accented text is untouched.
  static String repair(String s) {
    if (!_mojibake.hasMatch(s)) return s;
    final before = _mojibake.allMatches(s).length;
    // Map back through cp1252 reverse for chars latin1 can't encode.
    const reverse = {
      0x20AC: 0x80, 0x201A: 0x82, 0x0192: 0x83, 0x201E: 0x84,
      0x2026: 0x85, 0x2020: 0x86, 0x2021: 0x87, 0x02C6: 0x88,
      0x2030: 0x89, 0x0160: 0x8A, 0x2039: 0x8B, 0x0152: 0x8C,
      0x017D: 0x8E, 0x2018: 0x91, 0x2019: 0x92, 0x201C: 0x93,
      0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97,
      0x02DC: 0x98, 0x2122: 0x99, 0x0161: 0x9A, 0x203A: 0x9B,
      0x0153: 0x9C, 0x017E: 0x9E, 0x0178: 0x9F,
    };
    final bytes = <int>[];
    for (final rune in s.runes) {
      if (rune <= 0xFF) {
        bytes.add(rune);
      } else if (reverse.containsKey(rune)) {
        bytes.add(reverse[rune]!);
      } else {
        return s; // real non-latin text present; don't guess
      }
    }
    try {
      final fixed = utf8.decode(bytes);
      return _mojibake.allMatches(fixed).length < before ? fixed : s;
    } catch (_) {
      return s;
    }
  }
}
