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

/// One-tap free-provider templates. No secret is hardcoded (a key
/// in a distributed app is public and shared-quota abuse would
/// kill it for everyone): a preset fills endpoint + models, the
/// user registers and pastes their OWN free key. Free tiers change;
/// quota wording says "以官网为准 / per provider".
class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.nameZh,
    required this.nameEn,
    required this.endpoint,
    required this.whisperModel, // '' = chat-only provider
    required this.chatModel,
    required this.signupUrl,
    required this.noteZh,
    required this.noteEn,
  });
  final String id, nameZh, nameEn, endpoint, whisperModel, chatModel;
  final String signupUrl, noteZh, noteEn;
  String name(bool zh) => zh ? nameZh : nameEn;
  String note(bool zh) => zh ? noteZh : noteEn;

  /// Fill endpoint/models, keep the user's key + target language.
  void applyTo(AiConfig cfg) {
    cfg.endpoint = endpoint;
    if (whisperModel.isNotEmpty) cfg.whisperModel = whisperModel;
    cfg.chatModel = chatModel;
  }
}

const aiProviderPresets = <AiProviderPreset>[
  AiProviderPreset(
    id: 'siliconflow',
    nameZh: '硅基流动（国内免费）',
    nameEn: 'SiliconFlow (free, CN)',
    endpoint: 'https://api.siliconflow.cn/v1',
    whisperModel: 'FunAudioLLM/SenseVoiceSmall',
    chatModel: 'Qwen/Qwen2.5-7B-Instruct',
    signupUrl: 'https://cloud.siliconflow.cn/account/ak',
    noteZh: '国内直连；小模型免费（需实名），额度以官网为准',
    noteEn: 'Direct in China; small models free (real-name check)',
  ),
  AiProviderPreset(
    id: 'groq',
    nameZh: 'Groq（海外免费）',
    nameEn: 'Groq (free)',
    endpoint: 'https://api.groq.com/openai/v1',
    whisperModel: 'whisper-large-v3-turbo',
    chatModel: 'openai/gpt-oss-120b',
    signupUrl: 'https://console.groq.com/keys',
    noteZh: '转录额度大；大陆需海外网络',
    noteEn: 'Generous transcription quota; no card needed',
  ),
  AiProviderPreset(
    id: 'gemini',
    nameZh: 'Gemini（海外免费·仅翻译/对话）',
    nameEn: 'Gemini (free, chat only)',
    endpoint: 'https://generativelanguage.googleapis.com/v1beta/openai/',
    whisperModel: '',
    chatModel: 'gemini-3.5-flash-lite',
    signupUrl: 'https://aistudio.google.com/apikey',
    noteZh: '仅聊天/翻译；大陆/港澳不可用',
    noteEn: 'Chat/translation only; region restrictions apply',
  ),
  AiProviderPreset(
    id: 'openrouter',
    nameZh: 'OpenRouter（免费模型·仅翻译/对话）',
    nameEn: 'OpenRouter (free models, chat only)',
    endpoint: 'https://openrouter.ai/api/v1',
    whisperModel: '',
    chatModel: 'openrouter/free',
    signupUrl: 'https://openrouter.ai/settings/keys',
    noteZh: '免费模型约 50 次/天，以官网为准',
    noteEn: 'Free models ~50 req/day, per provider',
  ),
];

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
      // Zero-config default: MyMemory anonymous translation
      // (no key, per-IP quota). Transcription/dialogue have no
      // legitimate no-key cloud option and stay BYO-key.
      return translateFree(lines,
          targetLang: cfg.targetLang, onProgress: onProgress);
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

  /// MyMemory anonymous translation: no key, ~5000 chars/day/IP,
  /// q capped at 500 bytes so lines batch under ~450 bytes.
  /// HTTP stays 200 on quota errors: check responseStatus.
  static Future<int> translateFree(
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
          throw Exception(
              'Free translation quota reached today; configure your own free key in Settings.');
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
