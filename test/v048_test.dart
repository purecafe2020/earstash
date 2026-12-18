import 'dart:convert';

import 'package:earstash/core/feed_labels.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  group('feed labels (human-readable RSS)', () {
    test('platform from host, type from words/category', () {
      expect(platformOf('https://www.ximalaya.com/album/1.xml'), '喜马拉雅');
      expect(platformOf('https://feed.xyzfm.space/x'), '小宇宙');
      expect(platformOf('https://feeds.fireside.fm/latetalk/rss'), 'Fireside');
      expect(typeKeyOf(title: '重生末日囤货|免费有声小说'), 'novel');
      expect(typeKeyOf(title: 'LibriVox audiobook'), 'audiobook');
      expect(typeKeyOf(title: '晚点聊'), 'podcast');
      expect(typeKeyOf(categoryKey: 'novel'), 'novel');
    });

    test('label line: type/platform/lang/count/update, no raw URL', () {
      final line = feedLabelLine(
        zh: true,
        feedUrl: 'https://www.ximalaya.com/album/113753641.xml',
        title: '东北诡事：我有一双阴阳眼 | 悬疑灵异 | 精品有声书',
        lang: 'zh',
        episodeCount: 153,
        updated: DateTime.now(),
      );
      expect(line, contains('喜马拉雅'));
      expect(line, contains('153 集'));
      expect(line, contains('今天更新'));
      expect(line, isNot(contains('http')));
    });

    test('rss parse keeps human metadata', () {
      const xml = '''<?xml version="1.0"?><rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel>
<title>东北诡事</title><description>&lt;p&gt;悬疑有声书&lt;/p&gt;</description>
<language>zh-cn</language><itunes:author>某主播</itunes:author>
<itunes:category text="Fiction"/>
<item><title>001</title><guid>g1</guid>
<pubDate>Wed, 24 Dec 2025 00:00:00 GMT</pubDate>
<enclosure url="https://cdn.example.com/1.m4a" type="audio/mp4"/></item>
</channel></rss>''';
      final sub = Rss.parse('https://www.ximalaya.com/album/1.xml', xml);
      expect(sub.author, '某主播');
      expect(sub.language, 'zh-cn');
      expect(sub.category, 'Fiction');
      expect(sub.description, contains('悬疑有声书'));
      expect(sub.updated, isNotNull);
    });
  });

  group('multi-directory search', () {
    test('gpodder + fyyd parsers label their source', () {
      final g = PodcastSearch.parseGpodder(
        jsonEncode([
          {
            'url': 'https://feeds.example.com/a.xml',
            'title': 'A',
            'author': 'x',
            'logo_url': 'https://img.example.com/a.jpg',
          },
          {'url': 'notaurl', 'title': 'bad'},
        ]),
      );
      expect(g.single.source, 'gpodder');
      final f = PodcastSearch.parseFyyd(
        jsonEncode({
          'data': [
            {
              'xmlURL': 'https://feeds.example.com/b.xml',
              'title': 'B',
              'imgURL': 'https://img.example.com/b.jpg',
              'language': 'en',
            },
          ],
        }),
      );
      expect(f.single.source, 'fyyd');
      expect(f.single.language, 'en');
    });

    test('search merges Apple + gpodder + fyyd, deduped', () async {
      String apple(List<String> feeds) => jsonEncode({
        'results': [
          for (final x in feeds)
            {'collectionName': x, 'artistName': 'a', 'feedUrl': x},
        ],
      });
      final results = await PodcastSearch.search(
        'history',
        zh: false,
        retryDelay: Duration.zero,
        fetcher: (uri) async {
          if (uri.host.contains('itunes')) {
            return http.Response(apple(['https://a/1']), 200);
          }
          if (uri.host.contains('gpodder')) {
            return http.Response(
              jsonEncode([
                {'url': 'https://a/1', 'title': 'dup'},
                {'url': 'https://g/2', 'title': 'G'},
              ]),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'data': [
                {'xmlURL': 'https://f/3', 'title': 'F'},
              ],
            }),
            200,
          );
        },
      );
      expect(
        results.map((r) => r.feedUrl),
        containsAll(['https://a/1', 'https://g/2', 'https://f/3']),
      );
      expect(
        results.map((r) => r.source),
        containsAll(['Apple Podcasts', 'gpodder', 'fyyd']),
      );
    });

    test('zh storefronts widened', () {
      expect(PodcastSearch.countriesFor(zh: true).take(4), ['CN', 'US', 'HK', 'TW']);
    });
  });

  group('home精选 personalization', () {
    test('home shows a subset, never whole catalog', () {
      final picks = homeFilteredRecommendations('zh', null);
      expect(picks.length, lessThanOrEqualTo(homePickLimit));
      expect(picks.length, lessThan(presetFeeds.length));
      expect(
        homeFilteredRecommendations('zh', 'en').length,
        lessThanOrEqualTo(homePickLimit),
      );
    });

    test('listened + liked categories lead; subscribed excluded', () {
      final novel = presetFeeds.firstWhere((p) => p.categoryKey == 'novel');
      final picks = featuredPicks(
        'zh',
        listenedFeedUrls: {novel.feedUrl},
        subscribedFeedUrls: {novel.feedUrl},
      );
      expect(picks.any((p) => p.feedUrl == novel.feedUrl), isFalse);
      expect(picks.first.categoryKey, 'novel');
      expect(pickReason(picks.first, zh: true, listenedFeedUrls: {novel.feedUrl}), '与最近在听同类');
    });

    test('catalog has novel + audiobook categories', () {
      expect(
        presetFeeds.where((p) => p.categoryKey == 'novel').length,
        greaterThanOrEqualTo(4),
      );
      expect(
        presetFeeds.where((p) => p.categoryKey == 'audiobook').length,
        greaterThanOrEqualTo(4),
      );
    });
  });
}
