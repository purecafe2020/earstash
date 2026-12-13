import 'dart:convert';

import 'package:http/http.dart' as http;

import 'i18n.dart';
import 'models.dart';

/// Link -> audio track. Public links only, user's own link.
/// Closed/paywalled platforms are refused honestly, never parsed:
/// 番茄 / 喜马拉雅 / 网易云 VIP / QQ音乐 VIP etc.
class LinkResolver {
  static const _closedHosts = [
    'fanqie', 'fqnovel', 'ximalaya', 'music.163.com', 'y.qq.com',
    'kugou', 'kuwo', 'migu', 'qidian', 'jjwxc',
  ];

  static bool isClosed(String url) =>
      _closedHosts.any((h) => url.toLowerCase().contains(h));

  static bool looksLikeFeed(String url) =>
      url.contains('.xml') ||
      url.contains('/feed') ||
      url.contains('rss') ||
      url.contains('xiaoyuzhoufm.com/podcast');

  static Future<Track> resolve(String input) async {
    final url = _extractUrl(input);
    if (url == null) throw Exception(L.t('unsupported_link'));
    if (isClosed(url)) throw Exception(L.t('closed_platform'));
    final uri = Uri.parse(url);
    final host = uri.host.toLowerCase();
    if (host.contains('bilibili.com') || host == 'b23.tv') {
      return _bilibili(url);
    }
    if (host.contains('youtube.com') || host == 'youtu.be') {
      return _youtube(url);
    }
    throw Exception(L.t('unsupported_link'));
  }

  static String? _extractUrl(String input) {
    final m = RegExp(r'https?://[^\s，。；、）】]+').firstMatch(input);
    return m?.group(0);
  }

  // ---- Bilibili: view API -> cid, playurl DASH -> best audio ----
  static Future<Track> _bilibili(String url) async {
    var target = url;
    if (Uri.parse(url).host == 'b23.tv') {
      final res = await http.get(Uri.parse(url),
          headers: {'User-Agent': _ua}).timeout(const Duration(seconds: 15));
      // http follows redirects; final URL not exposed, parse body for BV.
      final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(res.body)?.group(0);
      if (bv == null) throw Exception('Bilibili short link unresolved');
      target = 'https://www.bilibili.com/video/$bv';
    }
    final bv = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch(target)?.group(0);
    if (bv == null) throw Exception('No BV id in link');
    final view = await _getJson(
        'https://api.bilibili.com/x/web-interface/view?bvid=$bv');
    final data = view['data'] as Map<String, dynamic>?;
    if (data == null) throw Exception('Bilibili view failed: ${view['message']}');
    final cid = data['cid'];
    final title = (data['title'] as String?) ?? bv;
    final pic = data['pic'] as String?;
    final dur = data['duration'] as int?;
    final play = await _getJson(
        'https://api.bilibili.com/x/player/playurl?bvid=$bv&cid=$cid&fnval=16&fourk=1');
    final dash = (play['data'] as Map<String, dynamic>?)?['dash']
        as Map<String, dynamic>?;
    final audios = (dash?['audio'] as List?) ?? [];
    if (audios.isEmpty) {
      throw Exception('Bilibili returned no audio stream (login/region?)');
    }
    audios.sort((a, b) => ((b as Map)['bandwidth'] as num? ?? 0)
        .compareTo((a as Map)['bandwidth'] as num? ?? 0));
    final best = Map<String, dynamic>.from(audios.first as Map);
    return Track(
      id: 'bili:$bv',
      title: title,
      subtitle: 'Bilibili',
      uri: best['baseUrl'] as String,
      artwork: pic,
      source: TrackSource.link,
      durationSec: dur,
      headers: const {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': _ua,
      },
    );
  }

  // ---- YouTube: Innertube ANDROID client, audio-only adaptive format ----
  static Future<Track> _youtube(String url) async {
    final id = _ytId(url);
    if (id == null) throw Exception('No video id in link');
    final res = await http
        .post(
          Uri.parse(
              'https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
          headers: {
            'Content-Type': 'application/json',
            'User-Agent':
                'com.google.android.youtube/19.09.37 (Linux; U; Android 11) gzip',
            'X-YouTube-Client-Name': '3',
            'X-YouTube-Client-Version': '19.09.37',
          },
          body: jsonEncode({
            'context': {
              'client': {
                'clientName': 'ANDROID',
                'clientVersion': '19.09.37',
                'androidSdkVersion': 30,
                'hl': 'en',
                'gl': 'US',
              }
            },
            'videoId': id,
            'playbackContext': {
              'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'}
            },
            'contentCheckOk': true,
            'racyCheckOk': true,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('YouTube player HTTP ${res.statusCode}');
    }
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final status =
        (j['playabilityStatus'] as Map<String, dynamic>?)?['status'];
    if (status != 'OK') {
      final reason =
          (j['playabilityStatus'] as Map<String, dynamic>?)?['reason'];
      throw Exception('YouTube not playable: $status ${reason ?? ''}');
    }
    final details = j['videoDetails'] as Map<String, dynamic>? ?? {};
    final formats =
        ((j['streamingData'] as Map<String, dynamic>?)?['adaptiveFormats']
                as List?) ??
            [];
    final audios = formats
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((f) =>
            (f['mimeType'] as String? ?? '').startsWith('audio/') &&
            f['url'] != null)
        .toList()
      ..sort((a, b) {
        // Prefer m4a (mp4a) for player compatibility, then bitrate.
        final am = (a['mimeType'] as String).contains('mp4') ? 1 : 0;
        final bm = (b['mimeType'] as String).contains('mp4') ? 1 : 0;
        if (am != bm) return bm - am;
        return ((b['bitrate'] as num?) ?? 0)
            .compareTo((a['bitrate'] as num?) ?? 0);
      });
    if (audios.isEmpty) {
      throw Exception(
          'YouTube returned no direct audio format (ciphered/DRM/live?)');
    }
    final thumbs =
        ((details['thumbnail'] as Map<String, dynamic>?)?['thumbnails']
                as List?) ??
            [];
    return Track(
      id: 'yt:$id',
      title: (details['title'] as String?) ?? id,
      subtitle: (details['author'] as String?) ?? 'YouTube',
      uri: audios.first['url'] as String,
      artwork: thumbs.isEmpty
          ? null
          : (Map<String, dynamic>.from(thumbs.last as Map)['url'] as String?),
      source: TrackSource.link,
      durationSec: int.tryParse('${details['lengthSeconds'] ?? ''}'),
      headers: const {'User-Agent': _ua},
    );
  }

  static String? _ytId(String url) {
    final uri = Uri.parse(url);
    if (uri.host == 'youtu.be') {
      return uri.pathSegments.isEmpty ? null : uri.pathSegments.first;
    }
    final v = uri.queryParameters['v'];
    if (v != null) return v;
    final m = RegExp(r'/(?:shorts|live|embed)/([0-9A-Za-z_-]{6,})')
        .firstMatch(uri.path);
    return m?.group(1);
  }

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';

  static Future<Map<String, dynamic>> _getJson(String url) async {
    final res = await http.get(Uri.parse(url), headers: {
      'User-Agent': _ua,
      'Referer': 'https://www.bilibili.com/',
    }).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }
}
