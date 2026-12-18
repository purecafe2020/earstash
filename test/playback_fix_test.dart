import 'dart:async';
import 'dart:convert';

import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/rss.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Playback fix: RSS best-enclosure picking, Range probe + https
/// upgrade + friendly errors, feed-refresh retry matching, and
/// CN/US merged podcast search with retry.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => L.lang = 'zh');
  tearDown(() => L.lang = 'zh');

  group('RSS enclosure picking', () {
    String feed(String items) =>
        '<rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/">'
        '<channel><title>节目</title>$items</channel></rss>';

    test('video enclosure first does not shadow later audio', () {
      final sub = Rss.parse(
        'https://example.com/feed.xml',
        feed(
          '<item><title>a</title><guid>1</guid>'
          '<enclosure url="https://cdn.example.com/a.mp4" type="video/mp4"/>'
          '<enclosure url="https://cdn.example.com/a.mp3" type="audio/mpeg"/>'
          '</item>',
        ),
      );
      expect(sub.episodes.single.audioUrl, 'https://cdn.example.com/a.mp3');
    });

    test('media:content in media:group, octet-stream and empty type', () {
      final sub = Rss.parse(
        'https://example.com/feed.xml',
        feed(
          '<item><title>a</title><guid>1</guid>'
          '<media:group>'
          '<media:content url="https://cdn.example.com/cover.jpg" '
          'type="image/jpeg" medium="image"/>'
          '<media:content url="https://cdn.example.com/a.bin" '
          'type="application/octet-stream"/>'
          '</media:group></item>'
          '<item><title>b</title><guid>2</guid>'
          '<enclosure url="https://cdn.example.com/b.m4a"/></item>'
          '<item><title>c</title><guid>3</guid>'
          '<enclosure url="https://cdn.example.com/c" '
          'type="audio/octet-stream"/></item>',
        ),
      );
      expect(sub.episodes.map((e) => e.audioUrl), [
        'https://cdn.example.com/a.bin',
        'https://cdn.example.com/b.m4a',
        'https://cdn.example.com/c',
      ]);
    });

    test('relative and protocol-relative URLs resolve, whitespace trims', () {
      final sub = Rss.parse(
        'https://example.com/pod/feed.xml',
        feed(
          '<item><title>a</title><guid>1</guid>'
          '<enclosure url="  ../audio/a.mp3  " type="audio/mpeg"/></item>'
          '<item><title>b</title><guid>2</guid>'
          '<enclosure url="//cdn.example.com/b.mp3" type="audio/mpeg"/></item>',
        ),
      );
      expect(sub.episodes[0].audioUrl, 'https://example.com/audio/a.mp3');
      expect(sub.episodes[1].audioUrl, 'https://cdn.example.com/b.mp3');
    });

    test('audio-typed beats octet-stream; image-only item skipped', () {
      final sub = Rss.parse(
        'https://example.com/feed.xml',
        feed(
          '<item><title>a</title><guid>1</guid>'
          '<enclosure url="https://cdn.example.com/a.mp3" '
          'type="application/octet-stream"/>'
          '<media:content url="https://cdn.example.com/a.m4a" '
          'type="audio/x-m4a"/></item>'
          '<item><title>img</title><guid>2</guid>'
          '<enclosure url="https://cdn.example.com/x.jpg" '
          'type="image/jpeg"/></item>',
        ),
      );
      expect(sub.episodes.single.audioUrl, 'https://cdn.example.com/a.m4a');
    });

    test('matchEpisode by guid, then title, else null', () {
      const eps = [
        Episode(guid: 'g1', title: '第一集', audioUrl: 'https://x/1.mp3'),
        Episode(guid: 'g2', title: '第二集', audioUrl: 'https://x/2.mp3'),
      ];
      expect(
        Rss.matchEpisode(eps, guid: 'g2', title: '别的')?.audioUrl,
        'https://x/2.mp3',
      );
      expect(Rss.matchEpisode(eps, guid: 'gone', title: ' 第一集 ')?.guid, 'g1');
      expect(Rss.matchEpisode(eps, guid: 'gone', title: '没有'), isNull);
    });
  });

  group('PlaybackProbe', () {
    test('headers carry UA; track headers win case-insensitively', () {
      final h = PlaybackProbe.headersFor({
        'user-agent': 'Custom/1',
        'Referer': 'https://example.com/',
      });
      expect(h['user-agent'], 'Custom/1');
      expect(h.containsKey('User-Agent'), isFalse);
      expect(h['Referer'], 'https://example.com/');
      expect(PlaybackProbe.headersFor({})['User-Agent'], contains('Earstash'));
    });

    test('http failure falls back to https upgrade', () async {
      final seen = <String>[];
      final resolved = await PlaybackProbe.resolve(
        Uri.parse('http://cdn.example.com/a.mp3?sig=1'),
        const {},
        probe: (uri, headers) async {
          seen.add(uri.toString());
          expect(headers['User-Agent'], contains('Earstash'));
          return uri.scheme == 'https'
              ? const AudioProbeResult(ok: true, statusCode: 206)
              : const AudioProbeResult(
                  ok: false,
                  statusCode: 403,
                  reason: 'forbidden',
                );
        },
      );
      expect(resolved.uri.scheme, 'https');
      expect(resolved.uri.host, 'cdn.example.com');
      expect(resolved.headers['User-Agent'], contains('Earstash'));
      expect(seen.length, 2);
    });

    test('403/404/timeout become friendly host+reason, zh and en', () async {
      Future<String> message(AudioProbeResult r) async {
        try {
          await PlaybackProbe.resolve(
            Uri.parse('https://cdn.example.com/a.mp3'),
            const {},
            probe: (_, _) async => r,
          );
          fail('should throw');
        } on PlaybackException catch (e) {
          return e.message;
        }
      }

      final forbidden = await message(
        const AudioProbeResult(ok: false, statusCode: 403, reason: 'forbidden'),
      );
      expect(forbidden, contains('cdn.example.com'));
      expect(forbidden, contains('403'));
      expect(forbidden, contains('拒绝访问'));
      final notFound = await message(
        const AudioProbeResult(ok: false, statusCode: 404, reason: 'not_found'),
      );
      expect(notFound, contains('404'));
      final timeout = await message(
        const AudioProbeResult(ok: false, reason: 'timeout'),
      );
      expect(timeout, contains('超时'));
      L.lang = 'en';
      final en = await message(
        const AudioProbeResult(ok: false, statusCode: 403, reason: 'forbidden'),
      );
      expect(en, contains('refused access'));
      expect(en, contains('cdn.example.com'));
    });

    test('friendlyError never leaks raw exception text', () {
      final uri = Uri.parse('https://cdn.example.com/a.mp3');
      final raw = PlaybackProbe.friendlyError(
        Exception('PlayerException: Source error 404 blah'),
        uri: uri,
      );
      expect(raw, contains('404'));
      expect(raw, isNot(contains('PlayerException')));
      expect(
        PlaybackProbe.friendlyError(TimeoutException('x'), uri: uri),
        contains('超时'),
      );
      expect(
        PlaybackProbe.friendlyError(
          Exception('SocketException: failed host lookup'),
          uri: uri,
        ),
        contains('cdn.example.com'),
      );
    });

    test('playTracks failure lastError is friendly, not raw', () async {
      final player = PlayerController(
        Store(),
        audioInit: () async => throw StateError('no audio in test'),
      );
      final ok = await player.playTracks(const [
        Track(
          id: 't1',
          title: '节目',
          uri: 'https://cdn.example.com/a.mp3',
          source: TrackSource.podcast,
        ),
      ], 0);
      expect(ok, isFalse);
      expect(player.lastError, isNotNull);
      expect(player.lastError, isNot(contains('no audio in test')));
      expect(player.lastError, isNot(contains('StateError')));
    });
  });

  group('PodcastSearch multi-country', () {
    PodcastSearchResult r(String feed) =>
        PodcastSearchResult(title: feed, author: '', feedUrl: feed);

    test('zh searches CN+US+HK+TW, en searches US', () {
      expect(PodcastSearch.countriesFor(zh: true).take(4), ['CN', 'US', 'HK', 'TW']);
      expect(PodcastSearch.countriesFor(zh: false).first, 'US');
    });

    test('merge interleaves, dedupes by feed, caps at limit', () {
      final merged = PodcastSearch.mergeResults([
        [r('https://a/1'), r('https://a/2'), r('https://a/3')],
        [r('https://b/1'), r('https://a/2/'), r('https://b/2')],
      ], limit: 4);
      expect(merged.map((e) => e.feedUrl), [
        'https://a/1',
        'https://b/1',
        'https://a/2',
        'https://a/3',
      ]);
    });

    String body(List<String> feeds) => jsonEncode({
          'results': [
            for (final f in feeds)
              {'collectionName': f, 'artistName': 'x', 'feedUrl': f},
          ],
        });

    test('CN 500 retried once, US merged and deduped', () async {
      final calls = <String, int>{};
      final results = await PodcastSearch.search(
        '晚点聊',
        zh: true,
        retryDelay: Duration.zero,
        fetcher: (uri) async {
          final country = uri.queryParameters['country'];
          if (country == null) return http.Response('[]', 200);
          calls[country] = (calls[country] ?? 0) + 1;
          if (country == 'CN' && calls[country] == 1) {
            return http.Response('err', 500);
          }
          return http.Response(
            body(
              country == 'CN'
                  ? ['https://a/cn', 'https://a/shared']
                  : ['https://a/shared', 'https://a/us'],
            ),
            200,
          );
        },
      );
      expect(calls['CN'], 2);
      expect(calls.values.where((v) => v == 1).length, greaterThanOrEqualTo(7));
      expect(results.map((e) => e.feedUrl), [
        'https://a/cn',
        'https://a/shared',
        'https://a/us',
      ]);
    });

    test(
        'one country down still returns the other; both down throws '
        'friendly', () async {
      final results = await PodcastSearch.search(
        'x',
        zh: true,
        retryDelay: Duration.zero,
        fetcher: (uri) async {
          if (uri.queryParameters['country'] == null) {
            return http.Response('[]', 200);
          }
          if (uri.queryParameters['country'] == 'CN') {
            throw const Socketish();
          }
          return http.Response(body(['https://a/us']), 200);
        },
      );
      expect(results.single.feedUrl, 'https://a/us');

      await expectLater(
        PodcastSearch.search(
          'x',
          zh: true,
          retryDelay: Duration.zero,
          fetcher: (_) async => throw const Socketish(),
        ),
        throwsA(
          isA<PodcastSearchException>().having(
            (e) => e.message,
            'message',
            contains('搜索暂时失败'),
          ),
        ),
      );
    });
  });
}

class Socketish implements Exception {
  const Socketish();
  @override
  String toString() => 'SocketException: boom';
}
