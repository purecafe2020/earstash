import 'dart:convert';

import 'package:http/http.dart' as http;

import 'text_decode.dart';

class SubtitleLine {
  final Duration start;
  final Duration end;
  final String text;
  String? translation;
  SubtitleLine({
    required this.start,
    required this.end,
    required this.text,
    this.translation,
  });
  Map<String, dynamic> toJson() => {
        's': start.inMilliseconds,
        'e': end.inMilliseconds,
        't': text,
        'tr': translation,
      };
  factory SubtitleLine.fromJson(Map<String, dynamic> j) => SubtitleLine(
        start: Duration(milliseconds: j['s'] as int),
        end: Duration(milliseconds: j['e'] as int),
        text: j['t'] as String,
        translation: j['tr'] as String?,
      );
}

/// Podcast transcript (podcast:transcript) + SRT/VTT/JSON parsing.
class Subtitles {
  static Future<List<SubtitleLine>> fetch(String url, String? type) async {
    final res = await http.get(Uri.parse(url), headers: {
      'User-Agent': 'Earstash/0.2 (podcast client)',
    }).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('Transcript HTTP ${res.statusCode}');
    }
    final body = TextDecode.decodeBytes(res.bodyBytes,
        contentType: res.headers['content-type']);
    return parse(body, type: type);
  }

  static List<SubtitleLine> parse(String body, {String? type}) {
    final t = (type ?? '').toLowerCase();
    final trimmed = body.trimLeft();
    if (t.contains('json') || trimmed.startsWith('{') || trimmed.startsWith('[')) {
      final lines = _parseJson(body);
      if (lines.isNotEmpty) return lines;
    }
    if (t.contains('vtt') || trimmed.startsWith('WEBVTT')) {
      return _parseCues(body, vtt: true);
    }
    return _parseCues(body, vtt: false); // SRT (also plain fallback)
  }

  static final _cueTime = RegExp(
      r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})');
  static final _cueTimeShort = RegExp(
      r'(\d{1,2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2})[,.](\d{1,3})');

  static Duration _dur(String h, String m, String s, String ms) => Duration(
        hours: int.parse(h),
        minutes: int.parse(m),
        seconds: int.parse(s),
        milliseconds: int.parse(ms.padRight(3, '0')),
      );

  static List<SubtitleLine> _parseCues(String body, {required bool vtt}) {
    final out = <SubtitleLine>[];
    final blocks = body.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'));
    for (final block in blocks) {
      final lines = block.trim().split('\n');
      if (lines.isEmpty) continue;
      var i = 0;
      if (vtt && (lines[0].startsWith('WEBVTT') || lines[0].startsWith('NOTE'))) {
        continue;
      }
      // Skip cue number / identifier line.
      if (i < lines.length && !_cueTime.hasMatch(lines[i]) &&
          !_cueTimeShort.hasMatch(lines[i])) {
        i++;
      }
      if (i >= lines.length) continue;
      Duration? start, end;
      final m = _cueTime.firstMatch(lines[i]);
      if (m != null) {
        start = _dur(m.group(1)!, m.group(2)!, m.group(3)!, m.group(4)!);
        end = _dur(m.group(5)!, m.group(6)!, m.group(7)!, m.group(8)!);
      } else {
        final ms = _cueTimeShort.firstMatch(lines[i]);
        if (ms == null) continue;
        start = _dur('0', ms.group(1)!, ms.group(2)!, ms.group(3)!);
        end = _dur('0', ms.group(4)!, ms.group(5)!, ms.group(6)!);
      }
      final text = lines
          .sublist(i + 1)
          .join(' ')
          .replaceAll(RegExp(r'<[^>]+>'), '')
          .trim();
      if (text.isEmpty) continue;
      out.add(SubtitleLine(
          start: start, end: end, text: TextDecode.repair(text)));
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Podcast Index JSON transcript: {"segments":[{startTime,endTime,body}]}
  /// Also Whisper verbose_json segments {start,end,text}.
  static List<SubtitleLine> _parseJson(String body) {
    try {
      final j = jsonDecode(body);
      final List<dynamic> segs;
      if (j is Map && j['segments'] is List) {
        segs = j['segments'] as List;
      } else if (j is List) {
        segs = j;
      } else {
        return const [];
      }
      final out = <SubtitleLine>[];
      for (final s in segs) {
        if (s is! Map) continue;
        final start = (s['startTime'] ?? s['start']) as num?;
        final end = (s['endTime'] ?? s['end']) as num?;
        final text = (s['body'] ?? s['text']) as String?;
        if (start == null || text == null || text.trim().isEmpty) continue;
        out.add(SubtitleLine(
          start: Duration(milliseconds: (start * 1000).round()),
          end: Duration(
              milliseconds: (((end ?? start + 3)) * 1000).round()),
          text: TextDecode.repair(text.trim()),
        ));
      }
      out.sort((a, b) => a.start.compareTo(b.start));
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Index of line active at [pos], or last line before it (-1 if none).
  static int activeIndex(List<SubtitleLine> lines, Duration pos) {
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) ~/ 2;
      if (lines[mid].start <= pos) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}
