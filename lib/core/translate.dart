import 'dart:convert';

import 'package:http/http.dart' as http;

import 'subtitles.dart';

/// Zero-config subtitle translation via the MyMemory anonymous
/// endpoint: no account, no API key, nothing to configure in
/// Settings — tap translate and it works until the free per-IP
/// quota (~5000 chars/day) runs out, then it says so honestly.
/// (The old bring-your-own-key AI transcription / chat
/// translation / dialogue generation were removed 2026-12-25:
/// registering for a key and pasting endpoint + model names is
/// exactly the setup burden Earstash should not pass to users.)
class FreeTranslate {
  /// Translate lines in batches; fills [SubtitleLine.translation].
  /// Returns number translated. [targetLang] is the UI language
  /// ('zh' | 'en'). q is capped at 500 bytes upstream, so lines
  /// batch under ~450 bytes. HTTP stays 200 on quota errors:
  /// check responseStatus.
  static Future<int> translate(
    List<SubtitleLine> lines, {
    required String targetLang,
    void Function(int done, int total)? onProgress,
    Future<String> Function(Uri)? fetcher,
  }) async {
    final target = targetLang == 'zh' ? 'zh-CN' : targetLang;
    var done = 0;
    var i = 0;
    while (i < lines.length) {
      final batch = <SubtitleLine>[];
      var bytes = 0;
      while (i + batch.length < lines.length) {
        final line = lines[i + batch.length];
        final b = utf8.encode(line.text).length + 1;
        if (batch.isNotEmpty && bytes + b > 450) break;
        batch.add(line);
        bytes += b;
        if (bytes > 450) break;
      }
      final text = batch.map((e) => e.text).join('\n');
      final source =
          RegExp(r'[\u4e00-\u9fff]').hasMatch(text) ? 'zh-CN' : 'en';
      if (source == target) {
        for (final l in batch) {
          l.translation = l.text;
          done++;
        }
      } else {
        final uri = Uri.https('api.mymemory.translated.net', '/get',
            {'q': text, 'langpair': '$source|$target'});
        final body = fetcher != null
            ? await fetcher(uri)
            : (await http.get(uri).timeout(const Duration(seconds: 20))).body;
        final j = jsonDecode(body) as Map<String, dynamic>;
        final status = '${j['responseStatus']}';
        if (status != '200' || j['quotaFinished'] == true) {
          throw Exception(targetLang == 'zh'
              ? '免费翻译今日额度已用完，明天再试。'
              : 'Free translation quota reached today; try again tomorrow.');
        }
        final translated =
            ((j['responseData'] as Map?)?['translatedText'] as String?) ?? '';
        final parts = translated.split('\n');
        if (parts.length == batch.length) {
          for (var k = 0; k < batch.length; k++) {
            batch[k].translation = parts[k].trim();
            done++;
          }
        } else if (batch.length == 1 && translated.isNotEmpty) {
          batch.first.translation = translated.trim();
          done++;
        }
      }
      i += batch.length;
      onProgress?.call(i, lines.length);
    }
    return done;
  }
}
