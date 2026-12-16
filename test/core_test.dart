import 'package:earstash/core/chapter_split.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

const sampleFeed = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel>
<title>慢慢更新</title>
<itunes:image href="https://example.com/cover.jpg"/>
<item>
<title>第42期 · 出发</title>
<guid>ep42</guid>
<pubDate>Sun, 13 Dec 2026 08:00:00 +0800</pubDate>
<itunes:duration>1:02:03</itunes:duration>
<enclosure url="https://example.com/ep42.m4a" type="audio/x-m4a" length="123"/>
</item>
<item>
<title>第41期</title>
<guid>ep41</guid>
<itunes:duration>1800</itunes:duration>
<enclosure url="https://example.com/ep41.mp3" type="audio/mpeg"/>
</item>
<item>
<title>视频附件应跳过</title>
<enclosure url="https://example.com/v.mp4" type="video/mp4"/>
</item>
</channel>
</rss>
''';

void main() {
  group('RSS', () {
    test('parses channel, episodes, durations, dates', () {
      final sub = Rss.parse('https://example.com/feed.xml', sampleFeed);
      expect(sub.title, '慢慢更新');
      expect(sub.artwork, 'https://example.com/cover.jpg');
      expect(sub.episodes.length, 2);
      expect(sub.episodes.first.durationSec, 3723);
      expect(sub.episodes.first.published?.year, 2026);
      expect(sub.episodes.last.durationSec, 1800);
    });

    test('rejects non-feed', () {
      expect(() => Rss.parse('x', '<html></html>'), throwsException);
    });
  });

  group('OPML', () {
    test('round trip', () {
      final subs = [
        Subscription(feedUrl: 'https://a.example/feed', title: 'A 节目'),
        Subscription(feedUrl: 'https://b.example/rss', title: 'B'),
      ];
      final entries = Opml.parse(Opml.export(subs));
      expect(entries.length, 2);
      expect(entries.first.feedUrl, 'https://a.example/feed');
      expect(entries.first.title, 'A 节目');
    });
  });

  group('ChapterSplit', () {
    test('splits by Chinese chapter headings', () {
      final text = '''
序言部分，足够长。${'内容' * 150}
第一章 出发
${'正文一。' * 100}
第二章 在路上
${'正文二。' * 100}
第三章 到达
${'正文三。' * 100}
''';
      final s = ChapterSplit.split(text);
      expect(s.titles.length, 4); // 序章 + 3
      expect(s.titles[1], contains('第一章'));
      expect(s.texts[1], contains('正文一'));
    });

    test('chunks heading-less text by paragraphs', () {
      final text = List.generate(30, (i) => '段落$i。${'字' * 300}').join('\n\n');
      final s = ChapterSplit.split(text);
      expect(s.texts.length, greaterThan(1));
      for (final t in s.texts) {
        expect(t.length, lessThanOrEqualTo(8000));
      }
    });

    test('empty text', () {
      expect(ChapterSplit.split('  ').texts, isEmpty);
    });
  });

  group('Progress', () {
    test('fraction and finished', () {
      final p = Progress(
          trackId: 'x',
          positionSec: 90,
          durationSec: 100,
          updated: DateTime.now());
      expect(p.fraction, 0.9);
      expect(p.finished, isFalse);
      final done = Progress(
          trackId: 'x',
          positionSec: 97,
          durationSec: 100,
          updated: DateTime.now());
      expect(done.finished, isTrue);
    });
  });

  group('LinkResolver compliance', () {
    test('closed platforms refused', () {
      // Ximalaya: public free /sound/ pages attempted via og:audio,
      // albums/paywalled closed (2026-12-16 policy).
      expect(LinkResolver.classify('https://www.ximalaya.com/sound/1'),
          LinkKind.publicPage);
      expect(LinkResolver.classify('https://www.ximalaya.com/album/1'),
          LinkKind.closed);
      expect(LinkResolver.isClosed('https://music.163.com/song?id=1'), isTrue);
      expect(LinkResolver.isClosed('https://www.bilibili.com/video/BV1xx'), isFalse);
    });

    test('feed detection', () {
      expect(LinkResolver.looksLikeFeed('https://example.com/feed.xml'), isTrue);
      expect(LinkResolver.looksLikeFeed('https://youtu.be/abc'), isFalse);
    });
  });

  group('Models json', () {
    test('track round trip with headers', () {
      const t = Track(
        id: 'bili:BV1',
        title: '标题',
        uri: 'https://example.com/a.m4s',
        source: TrackSource.link,
        headers: {'Referer': 'https://www.bilibili.com/'},
      );
      final back = Track.fromJson(t.toJson());
      expect(back.headers['Referer'], 'https://www.bilibili.com/');
      expect(back.source, TrackSource.link);
    });
  });
}

// v0.2.0 additions are in test/v020_test.dart
