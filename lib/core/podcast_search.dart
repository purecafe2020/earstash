import 'dart:convert';

import 'package:http/http.dart' as http;

/// Online podcast discovery via Apple's public iTunes Search API
/// (no key, no account). Results carry the show's public RSS
/// feedUrl, which is what Earstash subscribes to — discovery is
/// strengthened without inventing results or scraping closed apps.
class PodcastSearchResult {
  const PodcastSearchResult({
    required this.title,
    required this.author,
    required this.feedUrl,
    this.artwork,
    this.genre,
  });
  final String title;
  final String author;
  final String feedUrl;
  final String? artwork;
  final String? genre;
}

class PodcastSearch {
  static Uri searchUri(String term, {required bool zh}) =>
      Uri.https('itunes.apple.com', '/search', {
        'term': term.trim(),
        'media': 'podcast',
        'entity': 'podcast',
        'limit': '25',
        'country': zh ? 'CN' : 'US',
      });

  /// Pure response parsing (unit-tested): only rows with a real
  /// public feedUrl survive, deduped by feed.
  static List<PodcastSearchResult> parseResults(String body) {
    final j = jsonDecode(body);
    if (j is! Map) return const [];
    final rows = j['results'];
    if (rows is! List) return const [];
    final seen = <String>{};
    final out = <PodcastSearchResult>[];
    for (final r in rows) {
      if (r is! Map) continue;
      final feed = (r['feedUrl'] as String?)?.trim() ?? '';
      if (!feed.startsWith('http') || !seen.add(feed)) continue;
      out.add(
        PodcastSearchResult(
          title:
              (r['collectionName'] as String?) ??
              (r['trackName'] as String?) ??
              feed,
          author: (r['artistName'] as String?) ?? '',
          feedUrl: feed,
          artwork:
              (r['artworkUrl600'] as String?) ??
              (r['artworkUrl100'] as String?),
          genre: r['primaryGenreName'] as String?,
        ),
      );
    }
    return out;
  }

  static Future<List<PodcastSearchResult>> search(
    String term, {
    required bool zh,
  }) async {
    final res = await http
        .get(searchUri(term, zh: zh), headers: {'User-Agent': 'Earstash/0.4'})
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('podcast search HTTP ${res.statusCode}');
    }
    return parseResults(utf8.decode(res.bodyBytes));
  }
}

/// True when the home input is a search phrase, not a link/feed:
/// no URL, no domain-like token. Links still go through parsing.
bool looksLikeSearchPhrase(String input) {
  final s = input.trim();
  if (s.isEmpty) return false;
  if (s.contains('http://') || s.contains('https://')) return false;
  if (RegExp(r'^[\w-]+(\.[\w-]+)+(/\S*)?$').hasMatch(s)) return false;
  return true;
}
