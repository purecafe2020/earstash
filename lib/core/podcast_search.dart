import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'i18n.dart';

/// Online discovery across public directories (no key, no account):
/// Apple Podcasts (CN/US/HK/TW storefronts for zh), gpodder.net and
/// fyyd.de. PodcastIndex/ListenNotes need a signed API key, so they
/// are deliberately not shipped keyless. Results carry the show's
/// public RSS feedUrl plus source/platform/type labels so users can
/// choose without reading raw URLs. One directory failing never
/// discards the others' results.
class PodcastSearchResult {
  const PodcastSearchResult({
    required this.title,
    required this.author,
    required this.feedUrl,
    this.artwork,
    this.genre,
    this.source = 'Apple Podcasts',
    this.episodeCount,
    this.updated,
    this.language,
  });
  final String title;
  final String author;
  final String feedUrl;
  final String? artwork;
  final String? genre;
  final String source; // directory the result came from
  final int? episodeCount;
  final DateTime? updated;
  final String? language;
}

class PodcastSearchException implements Exception {
  PodcastSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Injectable for tests; defaults to a real GET.
typedef PodcastSearchFetcher = Future<http.Response> Function(Uri uri);

class PodcastSearch {
  static const resultLimit = 120;
  static const _perCountryLimit = 60;
  static const pageSize = 20;

  static List<String> countriesFor({required bool zh}) => zh
      ? const ['CN', 'US', 'HK', 'TW', 'SG', 'JP', 'GB', 'AU']
      : const ['US', 'GB', 'AU', 'CA', 'DE', 'JP'];

  static Uri searchUri(
    String term, {
    required bool zh,
    String? country,
    int limit = _perCountryLimit,
  }) => Uri.https('itunes.apple.com', '/search', {
    'term': term.trim(),
    'media': 'podcast',
    'entity': 'podcast',
    'limit': '$limit',
    'country': country ?? (zh ? 'CN' : 'US'),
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
      if (!feed.startsWith('http') || !seen.add(_feedKey(feed))) continue;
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
          episodeCount: (r['trackCount'] as num?)?.toInt(),
          updated: DateTime.tryParse('${r['releaseDate'] ?? ''}'),
        ),
      );
    }
    return out;
  }

  static String _feedKey(String feed) {
    var k = feed.trim().toLowerCase();
    while (k.endsWith('/')) {
      k = k.substring(0, k.length - 1);
    }
    return k;
  }

  static Uri gpodderUri(String term) =>
      Uri.https('gpodder.net', '/search.json', {'q': term.trim()});

  static Uri fyydUri(String term) =>
      Uri.https('api.fyyd.de', '/0.2/search/podcast', {'title': term.trim()});

  /// gpodder.net public directory search (no key).
  static List<PodcastSearchResult> parseGpodder(String body) {
    final j = jsonDecode(body);
    if (j is! List) return const [];
    final seen = <String>{};
    final out = <PodcastSearchResult>[];
    for (final r in j) {
      if (r is! Map) continue;
      final feed = (r['url'] as String?)?.trim() ?? '';
      if (!feed.startsWith('http') || !seen.add(_feedKey(feed))) continue;
      out.add(
        PodcastSearchResult(
          title: (r['title'] as String?) ?? feed,
          author: (r['author'] as String?) ?? '',
          feedUrl: feed,
          artwork: r['logo_url'] as String?,
          source: 'gpodder',
        ),
      );
    }
    return out;
  }

  /// fyyd.de public directory search (no key).
  static List<PodcastSearchResult> parseFyyd(String body) {
    final j = jsonDecode(body);
    if (j is! Map || j['data'] is! List) return const [];
    final seen = <String>{};
    final out = <PodcastSearchResult>[];
    for (final r in j['data'] as List) {
      if (r is! Map) continue;
      final feed = (r['xmlURL'] as String?)?.trim() ?? '';
      if (!feed.startsWith('http') || !seen.add(_feedKey(feed))) continue;
      out.add(
        PodcastSearchResult(
          title: (r['title'] as String?) ?? feed,
          author: (r['author'] as String?) ?? '',
          feedUrl: feed,
          artwork: (r['imgURL'] as String?) ?? (r['thumbImageURL'] as String?),
          source: 'fyyd',
          language: r['language'] as String?,
        ),
      );
    }
    return out;
  }

  static Uri librivoxUri(String term) => Uri.https(
    'librivox.org',
    '/api/feed/audiobooks/',
    {'title': term.trim(), 'format': 'json', 'limit': '20'},
  );

  /// LibriVox public audiobook API (no key): rows carry url_rss,
  /// a real public feed, so results subscribe/play like podcasts.
  /// Verified 2026-12-20 (Pride and Prejudice -> librivox.org/rss/253).
  static List<PodcastSearchResult> parseLibrivox(String body) {
    final j = jsonDecode(body);
    if (j is! Map || j['books'] is! List) return const [];
    final seen = <String>{};
    final out = <PodcastSearchResult>[];
    for (final r in j['books'] as List) {
      if (r is! Map) continue;
      final feed = (r['url_rss'] as String?)?.trim() ?? '';
      if (!feed.startsWith('http') || !seen.add(_feedKey(feed))) continue;
      final authors = r['authors'];
      out.add(
        PodcastSearchResult(
          title: (r['title'] as String?) ?? feed,
          author: authors is List
              ? authors
                    .whereType<Map>()
                    .map(
                      (a) => '${a['first_name'] ?? ''} ${a['last_name'] ?? ''}'
                          .trim(),
                    )
                    .where((a) => a.isNotEmpty)
                    .join(', ')
              : '',
          feedUrl: feed,
          source: 'LibriVox',
          episodeCount: int.tryParse('${r['num_sections'] ?? ''}'),
          language: r['language'] as String?,
        ),
      );
    }
    return out;
  }

  /// Merge per-country lists round-robin (first list first) so a
  /// full CN page cannot crowd out US-only shows, deduped by feed
  /// URL, capped at [limit].
  static List<PodcastSearchResult> mergeResults(
    List<List<PodcastSearchResult>> groups, {
    int limit = resultLimit,
  }) {
    final seen = <String>{};
    final out = <PodcastSearchResult>[];
    var i = 0;
    var progressed = true;
    while (out.length < limit && progressed) {
      progressed = false;
      for (final group in groups) {
        if (i >= group.length) continue;
        progressed = true;
        final r = group[i];
        if (seen.add(_feedKey(r.feedUrl))) {
          out.add(r);
          if (out.length >= limit) break;
        }
      }
      i++;
    }
    return out;
  }

  static Future<List<PodcastSearchResult>> search(
    String term, {
    required bool zh,
    PodcastSearchFetcher? fetcher,
    Duration retryDelay = const Duration(milliseconds: 600),
  }) async {
    final fetch =
        fetcher ??
        (Uri uri) => http
            .get(uri, headers: {'User-Agent': 'Earstash/0.4'})
            .timeout(const Duration(seconds: 15));
    final countries = countriesFor(zh: zh);
    // Parallel per country; a country that still fails after its
    // retry contributes nothing instead of failing the whole search.
    final groups = await Future.wait([
      for (final country in countries)
        _searchCountry(
          term,
          country,
          fetch,
          retryDelay,
        ).then<List<PodcastSearchResult>?>((r) => r).catchError((_) => null),
    ]);
    // Extra public directories in parallel; failure = empty group.
    Future<List<PodcastSearchResult>?> extra(
      Uri uri,
      List<PodcastSearchResult> Function(String) parse,
    ) async {
      try {
        final res = await fetch(uri);
        return res.statusCode == 200 ? parse(utf8.decode(res.bodyBytes)) : null;
      } catch (_) {
        return null;
      }
    }

    final extras = await Future.wait([
      extra(gpodderUri(term), parseGpodder),
      extra(fyydUri(term), parseFyyd),
      extra(librivoxUri(term), parseLibrivox),
    ]);
    final all = [...groups, ...extras];
    if (all.every((g) => g == null)) {
      throw PodcastSearchException(L.t('search_failed'));
    }
    return mergeResults([for (final g in all) ?g]);
  }

  /// One storefront, retried once on network/timeout/429/5xx or a
  /// garbled body. Other 4xx are not retried (they will not heal).
  static Future<List<PodcastSearchResult>> _searchCountry(
    String term,
    String country,
    PodcastSearchFetcher fetch,
    Duration retryDelay,
  ) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0 && retryDelay > Duration.zero) {
        await Future<void>.delayed(retryDelay);
      }
      try {
        final res = await fetch(
          searchUri(term, zh: country == 'CN', country: country),
        );
        if (res.statusCode == 200) {
          return parseResults(utf8.decode(res.bodyBytes));
        }
        lastError = PodcastSearchException(L.t('search_failed'));
        if (res.statusCode != 429 && res.statusCode < 500) break;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? PodcastSearchException(L.t('search_failed'));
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

/// One-tap browse queries: content beyond exact-title search,
/// esp. novels/audiobooks (not a pure-podcast app).
const browseQueriesZh = [
  '有声小说',
  '有声书',
  '悬疑小说',
  '武侠',
  '历史故事',
  '相声评书',
  '儿童故事',
  '科幻小说',
  '言情小说',
  '名著朗读',
];
const browseQueriesEn = [
  'audiobook',
  'classic novel',
  'mystery story',
  'science fiction',
  'history',
  'comedy',
];
