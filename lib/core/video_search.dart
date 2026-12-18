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

  // Dedicated video search + guest buvid cookie: search/all/v2
  // without buvid commonly returns a single video card and
  // page 2 hits HTTP 412 risk control (verified 2026-12-18);
  // search/type with spi buvid returns 20/page and pages fine.
  static String? _buvid;

  static Future<String> _ensureBuvid() async {
    if (_buvid != null) return _buvid!;
    final res = await http
        .get(Uri.https('api.bilibili.com', '/x/frontend/finger/spi'),
            headers: {'User-Agent': _ua})
        .timeout(const Duration(seconds: 10));
    final data = (jsonDecode(res.body) as Map)['data'] as Map;
    return _buvid = 'buvid3=${data['b_3']}; buvid4=${data['b_4']}';
  }

  static List<VideoResult> parseBilibiliType(Map<String, dynamic> json) {
    if (json['code'] != 0) {
      throw Exception('Bilibili search error ${json['code']}');
    }
    final out = <VideoResult>[];
    for (final v in ((json['data'] as Map)['result'] as List? ?? [])) {
      final m = v as Map;
      final bvid = (m['bvid'] ?? '') as String;
      if (bvid.isEmpty) continue;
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
    return out;
  }

  static Future<({List<VideoResult> results, bool hasMore})> bilibiliPage(
      String q, int page) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final cookie = await _ensureBuvid();
      final res = await http.get(
        Uri.https('api.bilibili.com', '/x/web-interface/search/type', {
          'search_type': 'video',
          'keyword': q,
          'page': '$page',
          'page_size': '20',
          'order': 'totalrank',
        }),
        headers: {
          'User-Agent': _ua,
          'Referer': 'https://search.bilibili.com/',
          'Cookie': cookie,
        },
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode == 412 && attempt == 0) {
        _buvid = null; // stale buvid: refresh once, then honest fail
        continue;
      }
      if (res.statusCode != 200) {
        throw Exception('Bilibili search HTTP ${res.statusCode}');
      }
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final results = parseBilibiliType(json);
      final pages = ((json['data'] as Map)['numPages'] as num?)?.toInt() ?? 1;
      return (results: results, hasMore: page < pages && results.isNotEmpty);
    }
    throw Exception('Bilibili search HTTP 412');
  }

  static Future<List<VideoResult>> bilibili(String q) async =>
      (await bilibiliPage(q, 1)).results;

  static List<VideoResult> parseYoutube(dynamic node) {
    final out = <VideoResult>[];
    String runs(dynamic x) => ((x as Map?)?['runs'] as List? ?? [])
        .map((r) => (r as Map)['text'] ?? '')
        .join();
    void walk(dynamic n) {
      if (n is Map) {
        // Classic renderer.
        final vr = n['videoRenderer'] ?? n['compactVideoRenderer'];
        if (vr is Map && vr['videoId'] is String) {
          final thumbs =
              ((vr['thumbnail'] as Map?)?['thumbnails'] as List? ?? []);
          out.add(VideoResult(
            title: runs(vr['title']),
            author: runs(vr['ownerText'] ?? vr['shortBylineText']),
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
        // Newer lockup renderer (rolled out per-egress; without
        // this a search page parses to zero results = "broken").
        final lk = n['lockupViewModel'];
        if (lk is Map && lk['contentId'] is String &&
            (lk['contentType'] == null ||
                '${lk['contentType']}'.contains('VIDEO'))) {
          final meta = (lk['metadata'] as Map?)?['lockupMetadataViewModel']
              as Map?;
          final title =
              ((meta?['title'] as Map?)?['content'] ?? '') as String;
          final rows = (((meta?['metadata'] as Map?)?['contentMetadataViewModel']
                  as Map?)?['metadataRows'] as List?) ??
              [];
          var author = '';
          if (rows.isNotEmpty) {
            final parts =
                ((rows.first as Map)['metadataParts'] as List?) ?? [];
            if (parts.isNotEmpty) {
              author =
                  (((parts.first as Map)['text'] as Map?)?['content'] ?? '')
                      as String;
            }
          }
          final sources = ((((lk['contentImage'] as Map?)?['thumbnailViewModel']
                      as Map?)?['image'] as Map?)?['sources'] as List?) ??
              [];
          out.add(VideoResult(
            title: title,
            author: author,
            duration: '',
            cover: sources.isEmpty
                ? null
                : (sources.last as Map)['url'] as String?,
            url: 'https://www.youtube.com/watch?v=${lk['contentId']}',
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

  static String? youtubeContinuation(dynamic node) {
    String? found;
    void walk(dynamic n) {
      if (found != null) return;
      if (n is Map) {
        final c = n['continuationItemRenderer'];
        if (c is Map) {
          final token = (((c['continuationEndpoint'] as Map?)?[
                  'continuationCommand'] as Map?)?['token']) as String?;
          if (token != null && token.isNotEmpty) found = token;
        }
        n.values.forEach(walk);
      } else if (n is List) {
        n.forEach(walk);
      }
    }

    walk(node);
    return found;
  }

  // Guest visitorData, same lesson as the player resolver:
  // without it a flagged egress gets bot-checked/empty search
  // while playback (which sends it) still works.
  static String? _ytVisitorData;
  static DateTime? _ytVisitorAt;

  static Future<String?> _ensureYtVisitorData({bool force = false}) async {
    final at = _ytVisitorAt;
    if (!force &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 30)) {
      return _ytVisitorData;
    }
    try {
      final res = await http
          .get(Uri.parse('https://www.youtube.com/'),
              headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 8));
      final m = RegExp(r'"visitorData"\s*:\s*"([^"]+)"')
          .firstMatch(utf8.decode(res.bodyBytes, allowMalformed: true));
      final raw = m?.group(1);
      _ytVisitorData = raw == null
          ? null
          : (jsonDecode('"$raw"') as String? ?? raw);
    } catch (_) {
      _ytVisitorData = null;
    }
    _ytVisitorAt = DateTime.now();
    return _ytVisitorData;
  }

  static Future<({List<VideoResult> results, String? next})> youtubePage(
      String q,
      {String? continuation}) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final vd = await _ensureYtVisitorData(force: attempt > 0);
      final res = await http
          .post(
            Uri.parse(
                'https://www.youtube.com/youtubei/v1/search?prettyPrint=false'),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': _ua,
              'X-Goog-Visitor-Id': ?vd,
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20261201.00.00',
                  'hl': 'en',
                  'visitorData': ?vd,
                }
              },
              'query': ?(continuation == null ? q : null),
              'continuation': ?continuation,
            }),
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        // Bot-check/rate-limit: one retry with fresh visitorData.
        if (attempt == 0 &&
            (res.statusCode == 403 || res.statusCode == 429)) {
          continue;
        }
        throw Exception('YouTube search HTTP ${res.statusCode}');
      }
      final json = jsonDecode(res.body);
      final results = parseYoutube(json);
      // Empty first page on a flagged egress: retry once fresh.
      if (results.isEmpty && continuation == null && attempt == 0) continue;
      return (results: results, next: youtubeContinuation(json));
    }
    throw Exception('YouTube search HTTP 403');
  }

  static Future<List<VideoResult>> youtube(String q) async =>
      (await youtubePage(q)).results;
}
