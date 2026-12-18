import 'dart:io';

import 'package:earstash/core/export.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String id, String title, String uri,
        {String subtitle = '', int? durationSec, DateTime? published}) =>
    Track(
      id: id,
      title: title,
      subtitle: subtitle,
      uri: uri,
      source: TrackSource.podcast,
      durationSec: durationSec,
      published: published,
    );

void main() {
  group('curated catalog', () {
    test('80 verified feeds, zh+en, unique https URLs, known categories',
        () {
      expect(presetFeeds.length, 80);
      expect(presetFeeds.where((p) => p.lang == 'zh').length, 39);
      expect(presetFeeds.where((p) => p.lang == 'en').length, 41);
      final urls = presetFeeds.map((p) => p.feedUrl).toSet();
      expect(urls.length, presetFeeds.length, reason: 'duplicate feed URL');
      for (final p in presetFeeds) {
        expect(p.feedUrl, startsWith('https://'), reason: p.title);
        expect(catalogCategories.containsKey(p.categoryKey), isTrue,
            reason: p.title);
        expect(p.descZh, isNotEmpty, reason: p.title);
        expect(p.descEn, isNotEmpty, reason: p.title);
        expect(LinkResolver.classify(p.feedUrl), LinkKind.feed,
            reason: p.title);
      }
    });

    test('home recommendations: preferred language first, all feeds', () {
      final zh = homeRecommendations('zh');
      expect(zh.length, presetFeeds.length);
      expect(zh.take(39).every((p) => p.lang == 'zh'), isTrue);
      expect(zh.skip(39).every((p) => p.lang == 'en'), isTrue);
      final en = homeRecommendations('en');
      expect(en.take(41).every((p) => p.lang == 'en'), isTrue);
      expect(en.map((p) => p.feedUrl).toSet().length, presetFeeds.length);
    });

    test('catalogByCategory: every feed once, category order kept', () {
      final byCat = catalogByCategory('zh');
      expect(byCat.keys.toList(),
          catalogCategories.keys.where(byCat.containsKey).toList());
      final all = byCat.values.expand((e) => e).toList();
      expect(all.length, presetFeeds.length);
      for (final e in byCat.entries) {
        expect(e.value.every((p) => p.categoryKey == e.key), isTrue);
        // zh feeds lead each rail for a zh UI.
        final firstEn = e.value.indexWhere((p) => p.lang == 'en');
        if (firstEn >= 0) {
          expect(e.value.skip(firstEn).every((p) => p.lang == 'en'), isTrue);
        }
      }
    });

    test('filter by language, category and search text', () {
      expect(filterCatalog(lang: 'zh').every((p) => p.lang == 'zh'), isTrue);
      expect(filterCatalog(lang: 'zh').length, 39);
      final news = filterCatalog(categoryKey: 'news');
      expect(news, isNotEmpty);
      expect(news.every((p) => p.categoryKey == 'news'), isTrue);
      expect(filterCatalog(query: '故事').map((p) => p.title),
          contains('故事FM'));
      expect(filterCatalog(query: 'huberman').single.title, 'Huberman Lab');
      expect(filterCatalog(lang: 'zh', categoryKey: 'news'), isEmpty);
      expect(filterCatalog().length, presetFeeds.length);
    });
  });

  group('RSS generation (link -> RSS)', () {
    test('escaping, enclosure types, skipped local/text, re-parseable', () {
      final playlist = Playlist(id: 'p1', name: 'A & B <精选>', tracks: [
        _track('t1', 'Tom & Jerry <live> "quoted"',
            'https://example.com/ep1.mp3?sig=a&b=c',
            subtitle: '5 < 6 & 7 > 2',
            durationSec: 61,
            published: DateTime.utc(2026, 12, 16, 1, 2, 3)),
        _track('t2', 'M4A episode', 'https://example.com/ep2.m4a'),
        _track('t3', 'HLS stream', 'https://example.com/live.m3u8'),
        _track('local:/x.mp3', 'Local file', '/home/user/x.mp3'),
        _track('book:1:0', 'Text chapter', ''),
      ]);
      final r = PlaylistExport.rss(playlist,
          now: DateTime.utc(2026, 12, 16, 8));
      expect(r.included, 3);
      expect(r.skipped, 2);
      expect(r.content, contains('A &amp; B &lt;精选>'));
      expect(r.content, contains('Tom &amp; Jerry &lt;live>'));
      expect(r.content, contains('type="audio/mpeg"'));
      expect(r.content, contains('type="audio/x-m4a"'));
      expect(r.content, contains('type="application/vnd.apple.mpegurl"'));
      expect(r.content, contains('Wed, 16 Dec 2026 01:02:03 GMT'));
      // Round-trip through our own RSS parser (audio enclosures only;
      // the m3u8 item is skipped by the parser's audio filter).
      final sub = Rss.parse('https://example.com/feed.xml', r.content);
      expect(sub.title, 'A & B <精选>');
      expect(sub.episodes.length, 2);
      expect(sub.episodes.first.title, 'Tom & Jerry <live> "quoted"');
      expect(sub.episodes.first.audioUrl,
          'https://example.com/ep1.mp3?sig=a&b=c');
      expect(sub.episodes.first.durationSec, 61);
    });

    test('single parsed link converts to one-item RSS', () {
      final r = RssFeedGen.fromTrack(_track(
          'yt:abc', 'A video', 'https://rr.example.com/videoplayback'));
      expect(r.included, 1);
      expect(r.content, contains('<rss'));
      expect(r.content, contains('type="audio/mpeg"')); // unknown -> mpeg
    });

    test('enclosure type table', () {
      expect(RssFeedGen.enclosureType('https://x/a.mp3'), 'audio/mpeg');
      expect(RssFeedGen.enclosureType('https://x/a.M4A?y=1'), 'audio/x-m4a');
      expect(RssFeedGen.enclosureType('https://x/a.aac'), 'audio/aac');
      expect(RssFeedGen.enclosureType('https://x/a.ogg'), 'audio/ogg');
      expect(RssFeedGen.enclosureType('https://x/a.opus'), 'audio/opus');
      expect(RssFeedGen.enclosureType('https://x/a.wav'), 'audio/wav');
      expect(RssFeedGen.enclosureType('https://x/a.flac'), 'audio/flac');
      expect(RssFeedGen.enclosureType('https://x/a.mp4'), 'video/mp4');
    });

    test('rfc822 weekday/month/GMT', () {
      expect(RssFeedGen.rfc822(DateTime.utc(2026, 1, 1)),
          'Thu, 01 Jan 2026 00:00:00 GMT');
    });
  });

  group('playlist OPML / M3U / text', () {
    final playlist = Playlist(id: 'p2', name: '我的播单 & more', tracks: [
      _track('t1', '第一集 & <x>', 'https://example.com/1.mp3',
          subtitle: '某播客', durationSec: 120),
      _track('t2', 'Second', 'https://example.com/2.m4a'),
      _track('book:1:0', 'Text chapter', ''),
    ]);

    test('OPML round-trip preserves name/titles/urls/subtitle/duration', () {
      final r = PlaylistExport.opml(playlist);
      expect(r.included, 2);
      expect(r.skipped, 1);
      final back = PlaylistExport.parseOpml(r.content);
      expect(back, isNotNull);
      expect(back!.name, '我的播单 & more');
      expect(back.tracks.length, 2);
      expect(back.tracks.first.title, '第一集 & <x>');
      expect(back.tracks.first.uri, 'https://example.com/1.mp3');
      expect(back.tracks.first.subtitle, '某播客');
      expect(back.tracks.first.durationSec, 120);
    });

    test('subscription OPML is not mistaken for a playlist (and vice versa)',
        () {
      final subsOpml = Opml.export([
        Subscription(feedUrl: 'https://example.com/feed.xml', title: 'Show'),
      ]);
      expect(PlaylistExport.parseOpml(subsOpml), isNull);
      final playlistOpml = PlaylistExport.opml(playlist).content;
      expect(Opml.parse(playlistOpml), isEmpty);
      expect(Opml.parse(subsOpml).single.feedUrl,
          'https://example.com/feed.xml');
    });

    test('M3U: EXTINF, http only, skipped counted', () {
      final r = PlaylistExport.m3u(playlist);
      expect(r.included, 2);
      expect(r.skipped, 1);
      expect(r.content, startsWith('#EXTM3U\n'));
      expect(r.content, contains('#EXTINF:120,第一集 & <x>'));
      expect(r.content, contains('#EXTINF:-1,Second'));
      expect(r.content, contains('https://example.com/2.m4a'));
    });

    test('text export lists titles and URLs', () {
      final r = PlaylistExport.text(playlist);
      expect(r.content, contains('我的播单 & more'));
      expect(r.content, contains('1. 第一集 & <x>'));
      expect(r.content, contains('https://example.com/1.mp3'));
    });
  });

  group('free app, no gating', () {
    test('no paid-tier strings anywhere in lib/', () {
      const banned = [
        'Earstash Pro',
        'ProPage',
        'Gumroad',
        '99.99',
        '19.99',
        '小豆',
        '一次买断',
        'Buy once',
        'workspace_premium',
        'premium_voice',
        "Chip(label: Text('Pro'))",
        "'buy':",
        "'pro':",
        'license key',
        '授权码',
      ];
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      expect(files, isNotEmpty);
      for (final f in files) {
        final content = f.readAsStringSync();
        for (final b in banned) {
          expect(content.contains(b), isFalse,
              reason: '${f.path} contains banned paid-tier string: $b');
        }
      }
    });
  });
}
