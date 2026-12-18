import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'i18n.dart';

/// Online podcast discovery via Apple's public iTunes Search API
/// (no key, no account). Results carry the show's public RSS
/// feedUrl, which is what Earstash subscribes to — discovery is
/// strengthened without inventing results or scraping closed apps.
///
/// Chinese search queries BOTH the CN and US storefronts: many zh
/// shows are only listed in US (and vice versa), so a CN-only search
/// silently missed them. Results are interleaved, deduped by feed,
/// and capped; each storefront gets one retry, and one storefront
/// failing never discards the other's results.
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

class PodcastSearchException implements Exception {
  PodcastSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Injectable for tests; defaults to a real GET.
typedef PodcastSearchFetcher = Future<http.Response> Function(Uri uri);

class PodcastSearch {
  static const resultLimit = 25;
  static const _perCountryLimit = 25;

  static List<String> countriesFor({required bool zh}) =>
      zh ? const ['CN', 'US'] : const ['US'];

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
        _searchCountry(term, country, fetch, retryDelay)
            .then<List<PodcastSearchResult>?>((r) => r)
            .catchError((_) => null),
    ]);
    if (groups.every((g) => g == null)) {
      throw PodcastSearchException(L.t('search_failed'));
    }
    return mergeResults([for (final g in groups) ?g]);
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
