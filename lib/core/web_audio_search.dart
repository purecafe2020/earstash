import 'dart:convert';

import 'package:http/http.dart' as http;

import 'aggregate.dart';

/// Web audio search via DuckDuckGo Lite (no Baidu/Bing, no key):
/// closed platforms （云听/抖音精选/Spotify) expose no compliant
/// public search API, but their public content pages are indexed.
/// We query keyword + platform hint, keep only results on the
/// platform's own content domains/paths, and the user collects
/// them (official playback) — nothing is parsed or bypassed.
/// Verified 2026-12-20: Spotify show pages, 抖音精选
/// jingxuan.douyin.com/m/video, 云听 ytweb.radio.cn album pages
/// return real results. NOTE: 番茄畅听 content pages are barely
/// indexed, so it was removed as a search source (2026-12-20);
/// revisit when an official public search/API appears or its
/// indexing verifiably improves. Hub paste-collect remains.
class WebAudioResult {
  const WebAudioResult({
    required this.title,
    required this.url,
    required this.source,
  });
  final String title;
  final String url;
  final SearchSource source;
}

class WebAudioSearch {
  /// Query hint + accepted host/path per collect-only source.
  static (String, bool Function(Uri))? _spec(SearchSource s) => switch (s) {
    SearchSource.spotify => (
      'open.spotify.com',
      (u) =>
          u.host == 'open.spotify.com' &&
          (u.path.startsWith('/show/') || u.path.startsWith('/episode/')),
    ),
    SearchSource.douyinJingxuan => (
      '抖音精选 jingxuan.douyin.com',
      (u) => u.host == 'jingxuan.douyin.com' && u.path.contains('/video/'),
    ),
    SearchSource.yunting => (
      '云听 ytweb.radio.cn',
      (u) =>
          u.host.endsWith('radio.cn') &&
          (u.path.contains('albumDetail') ||
              u.path.contains('program') ||
              u.query.contains('columnId')),
    ),
    _ => null,
  };

  static bool supports(SearchSource s) => _spec(s) != null;

  static Uri searchUri(String term, SearchSource source) {
    final hint = _spec(source)!.$1;
    return Uri.https('lite.duckduckgo.com', '/lite/', {
      'q': '${term.trim()} $hint',
    });
  }

  /// Pure parser (unit-tested): result-link anchors, uddg redirect
  /// unwrapped, filtered to the platform's content pages, deduped.
  static List<WebAudioResult> parse(String html, SearchSource source) {
    final spec = _spec(source);
    if (spec == null) return const [];
    final accept = spec.$2;
    final re = RegExp(
      r'''href="([^"]+)"[^>]*class='result-link'>([^<]+)</a>''',
    );
    final seen = <String>{};
    final out = <WebAudioResult>[];
    for (final m in re.allMatches(html)) {
      var href = _unescape(m.group(1)!);
      if (href.startsWith('//')) href = 'https:$href';
      var uri = Uri.tryParse(href);
      if (uri == null) continue;
      final uddg = uri.queryParameters['uddg'];
      if (uddg != null) uri = Uri.tryParse(uddg);
      if (uri == null || !uri.hasScheme) continue;
      if (!accept(uri)) continue;
      final url = uri.toString();
      if (!seen.add(url)) continue;
      out.add(
        WebAudioResult(
          title: _unescape(m.group(2)!).trim(),
          url: url,
          source: source,
        ),
      );
      if (out.length >= 20) break;
    }
    return out;
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#x27;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static Future<List<WebAudioResult>> search(
    String term,
    SearchSource source,
  ) async {
    final res = await http
        .get(
          searchUri(term, source),
          headers: {'User-Agent': 'Mozilla/5.0 Earstash/1.0'},
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw Exception('DuckDuckGo HTTP ${res.statusCode}');
    }
    return parse(utf8.decode(res.bodyBytes), source);
  }
}
