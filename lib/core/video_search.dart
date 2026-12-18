import 'dart:convert';

import 'package:http/http.dart' as http;

/// In-app video search, no copy-paste: Bilibili public search
/// API (guest, verified 2026-12-18) and YouTube Innertube
/// public search (same route the resolver already uses).
/// Results are public videos only; click resolves + plays
/// in-app, or collects to hub/playlist. No login, no bypass:
/// member/region/DRM items fail honestly at resolve time.
class VideoResult {
  final String title;
  final String author;
  final String duration;
  final String? cover;
  final String url; // canonical public link fed to LinkResolver
  final String platform; // B站 | YouTube
  const VideoResult({
    required this.title,
    required this.author,
    required this.duration,
    required this.cover,
    required this.url,
    required this.platform,
  });
}

String stripTags(String s) =>
    s.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll('&quot;', '"').trim();

class VideoSearch {
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';

  static List<VideoResult> parseBilibili(Map<String, dynamic> json) {
    if (json['code'] != 0) {
      throw Exception('Bilibili search error ${json['code']}');
    }
    final out = <VideoResult>[];
    for (final sec in ((json['data'] as Map)['result'] as List? ?? [])) {
      if ((sec as Map)['result_type'] != 'video') continue;
      for (final v in (sec['data'] as List? ?? [])) {
        final m = v as Map;
        final bvid = (m['bvid'] ?? '') as String;
        if (bvid.isEmpty) continue; // live/other cards
        var pic = (m['pic'] ?? '') as String;
        if (pic.startsWith('//')) pic = 'https:$pic';
        out.add(VideoResult(
          title: stripTags((m['title'] ?? '') as String),
          author: (m['author'] ?? '') as String,
          duration: (m['duration'] ?? '') as String,
          cover: pic.isEmpty ? null : pic,
          url: 'https://www.bilibili.com/video/$bvid',
          platform: 'B站',
        ));
      }
    }
    return out;
  }

  static Future<List<VideoResult>> bilibili(String q) async {
    final res = await http.get(
      Uri.https('api.bilibili.com', '/x/web-interface/search/all/v2',
          {'keyword': q}),
      headers: {'User-Agent': _ua, 'Referer': 'https://www.bilibili.com'},
    ).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('Bilibili search HTTP ${res.statusCode}');
    }
    return parseBilibili(jsonDecode(res.body) as Map<String, dynamic>);
  }

  static List<VideoResult> parseYoutube(dynamic node) {
    final out = <VideoResult>[];
    void walk(dynamic n) {
      if (n is Map) {
        final vr = n['videoRenderer'];
        if (vr is Map && vr['videoId'] is String) {
          String runs(dynamic x) => ((x as Map?)?['runs'] as List? ?? [])
              .map((r) => (r as Map)['text'] ?? '')
              .join();
          final thumbs =
              ((vr['thumbnail'] as Map?)?['thumbnails'] as List? ?? []);
          out.add(VideoResult(
            title: runs(vr['title']),
            author: runs(vr['ownerText']),
            duration:
                ((vr['lengthText'] as Map?)?['simpleText'] ?? '') as String,
            cover: thumbs.isEmpty
                ? null
                : (thumbs.last as Map)['url'] as String?,
            url: 'https://www.youtube.com/watch?v=${vr['videoId']}',
            platform: 'YouTube',
          ));
          return;
        }
        n.values.forEach(walk);
      } else if (n is List) {
        n.forEach(walk);
      }
    }

    walk(node);
    final seen = <String>{};
    return out.where((r) => seen.add(r.url)).take(20).toList();
  }

  static Future<List<VideoResult>> youtube(String q) async {
    final res = await http
        .post(
          Uri.parse(
              'https://www.youtube.com/youtubei/v1/search?prettyPrint=false'),
          headers: {'Content-Type': 'application/json', 'User-Agent': _ua},
          body: jsonEncode({
            'context': {
              'client': {
                'clientName': 'WEB',
                'clientVersion': '2.20241201.00.00',
                'hl': 'en',
              }
            },
            'query': q,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('YouTube search HTTP ${res.statusCode}');
    }
    return parseYoutube(jsonDecode(res.body));
  }
}
