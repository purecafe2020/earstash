import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'dialogue.dart';
import 'subtitles.dart';
import 'text_decode.dart';

/// Bring-your-own-key AI: Whisper-compatible transcription + chat-model
/// subtitle translation. The user's key/endpoint only; nothing is sent
/// anywhere else, and costs bill to the user's provider account.
class AiConfig {
  String endpoint; // e.g. https://api.openai.com/v1
  String apiKey;
  String whisperModel;
  String chatModel;
  String targetLang; // translation target, e.g. zh / en
  AiConfig({
    this.endpoint = 'https://api.openai.com/v1',
    this.apiKey = '',
    this.whisperModel = 'whisper-1',
    this.chatModel = 'gpt-4o-mini',
    this.targetLang = 'zh',
  });
  bool get configured => apiKey.trim().isNotEmpty && endpoint.trim().isNotEmpty;
  String get base => endpoint.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, dynamic> toJson() => {
        'endpoint': endpoint,
        'apiKey': apiKey,
        'whisperModel': whisperModel,
        'chatModel': chatModel,
        'targetLang': targetLang,
      };
  factory AiConfig.fromJson(Map<String, dynamic> j) => AiConfig(
        endpoint: (j['endpoint'] as String?) ?? 'https://api.openai.com/v1',
        apiKey: (j['apiKey'] as String?) ?? '',
        whisperModel: (j['whisperModel'] as String?) ?? 'whisper-1',
        chatModel: (j['chatModel'] as String?) ?? 'gpt-4o-mini',
        targetLang: (j['targetLang'] as String?) ?? 'zh',
      );
}

class Ai {
  /// Most Whisper-compatible APIs cap uploads at 25 MB. We refuse
  /// honestly instead of silently truncating the episode.
  static const maxUploadBytes = 25 * 1024 * 1024;

  /// Transcribe a remote audio URL (downloaded to a temp file first)
  /// or a local file path. Returns timed subtitle lines.
  static Future<List<SubtitleLine>> transcribe(
      AiConfig cfg, String uri) async {
    if (!cfg.configured) {
      throw Exception('AI not configured (Settings → AI subtitles)');
    }
    File file;
    var cleanup = false;
    if (uri.startsWith('http')) {
      final res = await http.get(Uri.parse(uri), headers: {
        'User-Agent': 'Earstash/0.2 (podcast client)',
      }).timeout(const Duration(minutes: 5));
      if (res.statusCode != 200) {
        throw Exception('Audio download HTTP ${res.statusCode}');
      }
      if (res.bodyBytes.length > maxUploadBytes) {
        throw Exception(
            'Audio is ${(res.bodyBytes.length / 1048576).toStringAsFixed(1)} MB; '
            'transcription APIs cap uploads at 25 MB. '
            'Use a feed with built-in transcripts, or a shorter episode.');
      }
      final ext = _extOf(uri);
      file = File(
          '${Directory.systemTemp.path}/earstash-asr-${DateTime.now().millisecondsSinceEpoch}.$ext');
      await file.writeAsBytes(res.bodyBytes);
      cleanup = true;
    } else {
      file = File(uri);
      if (!await file.exists()) throw Exception('File not found: $uri');
      if (await file.length() > maxUploadBytes) {
        throw Exception(
            'File exceeds the 25 MB transcription upload cap.');
      }
    }
    try {
      final req = http.MultipartRequest(
          'POST', Uri.parse('${cfg.base}/audio/transcriptions'))
        ..headers['Authorization'] = 'Bearer ${cfg.apiKey.trim()}'
        ..fields['model'] = cfg.whisperModel
        ..fields['response_format'] = 'verbose_json'
        ..files.add(await http.MultipartFile.fromPath('file', file.path));
      final streamed = await req.send().timeout(const Duration(minutes: 10));
      final res = await http.Response.fromStream(streamed);
      if (res.statusCode != 200) {
        throw Exception(
            'Transcription HTTP ${res.statusCode}: ${_snippet(res.body)}');
      }
      final lines = Subtitles.parse(
          TextDecode.decodeBytes(res.bodyBytes,
              contentType: res.headers['content-type']),
          type: 'application/json');
      if (lines.isEmpty) {
        throw Exception('Transcription returned no timed segments.');
      }
      return lines;
    } finally {
      if (cleanup) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  static String _extOf(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final m = RegExp(r'\.(mp3|m4a|wav|ogg|opus|flac|mp4)$', caseSensitive: false)
        .firstMatch(path);
    return m?.group(1)?.toLowerCase() ?? 'mp3';
  }

  /// Translate lines in batches; fills [SubtitleLine.translation].
  /// Returns number translated. Throws with provider error on failure;
  /// already-translated batches are kept.
  static Future<int> translate(
    AiConfig cfg,
    List<SubtitleLine> lines, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (!cfg.configured) {
      throw Exception('AI not configured (Settings → AI subtitles)');
    }
    const batch = 40;
    var done = 0;
    for (var i = 0; i < lines.length; i += batch) {
      final slice = lines.sublist(
          i, i + batch > lines.length ? lines.length : i + batch);
      final numbered = [
        for (var k = 0; k < slice.length; k++) '${k + 1}. ${slice[k].text}'
      ].join('\n');
      final res = await http
          .post(
            Uri.parse('${cfg.base}/chat/completions'),
            headers: {
              'Authorization': 'Bearer ${cfg.apiKey.trim()}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': cfg.chatModel,
              'temperature': 0.2,
              'messages': [
                {
                  'role': 'system',
                  'content':
                      'Translate each numbered subtitle line into '
                          '${langName(cfg.targetLang)}. Reply with the same '
                          'numbering, one line per number, translation only.',
                },
                {'role': 'user', 'content': numbered},
              ],
            }),
          )
          .timeout(const Duration(minutes: 3));
      if (res.statusCode != 200) {
        throw Exception(
            'Translation HTTP ${res.statusCode}: ${_snippet(res.body)}');
      }
      final content = parseChatContent(res.body);
      final map = parseNumbered(content);
      for (var k = 0; k < slice.length; k++) {
        final tr = map[k + 1];
        if (tr != null && tr.isNotEmpty) {
          slice[k].translation = tr;
          done++;
        }
      }
      onProgress?.call(i + slice.length, lines.length);
    }
    return done;
  }

  /// Text -> two-host dialogue script via the user's chat model.
  /// Throws honestly when unconfigured / too long / unparseable;
  /// caller falls back to single-voice reading.
  static Future<List<DialogueLine>> generateDialogue(
      AiConfig cfg, String text, {required bool zh}) async {
    if (!cfg.configured) {
      throw Exception('AI not configured (Settings → AI subtitles)');
    }
    if (text.length > Dialogue.maxInputChars) {
      throw Exception(
          'Text is ${text.length} chars; dialogue cap is ${Dialogue.maxInputChars}. Split it.');
    }
    final res = await http
        .post(
          Uri.parse('${cfg.base}/chat/completions'),
          headers: {
            'Authorization': 'Bearer ${cfg.apiKey.trim()}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': cfg.chatModel,
            'temperature': 0.7,
            'messages': [
              {'role': 'system', 'content': Dialogue.systemPrompt(zh)},
              {'role': 'user', 'content': text},
            ],
          }),
        )
        .timeout(const Duration(minutes: 5));
    if (res.statusCode != 200) {
      throw Exception(
          'Dialogue HTTP ${res.statusCode}: ${_snippet(res.body)}');
    }
    final lines = Dialogue.parseScript(parseChatContent(res.body));
    if (lines.isEmpty) {
      throw Exception('Dialogue script had no A/B lines; try again.');
    }
    return lines;
  }

  static String langName(String code) => switch (code) {
        'zh' => 'Simplified Chinese',
        'en' => 'English',
        'ja' => 'Japanese',
        'ko' => 'Korean',
        _ => code,
      };

  static String parseChatContent(String body) {
    final j = jsonDecode(body) as Map<String, dynamic>;
    final choices = j['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw Exception('Translation response has no choices.');
    }
    final msg = (choices.first as Map)['message'] as Map?;
    return (msg?['content'] as String?) ?? '';
  }

  /// "1. text\n2. text" -> {1: text, 2: text}; tolerates missing dots.
  static Map<int, String> parseNumbered(String content) {
    final out = <int, String>{};
    for (final line in content.split('\n')) {
      final m = RegExp(r'^\s*(\d+)(?:[.)、:：]\s*|\s+)(.*)$').firstMatch(line);
      if (m != null) out[int.parse(m.group(1)!)] = m.group(2)!.trim();
    }
    return out;
  }

  static String _snippet(String s) =>
      s.length > 200 ? '${s.substring(0, 200)}…' : s;
}
