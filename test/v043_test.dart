import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home filter:精选 subset (<=12), category is true subset', () {
    // Superseded 2026-12-18: home no longer dumps the whole catalog;
    // null = personalized精选, language chips capped too, full list
    // behind 查看全部 (filterCatalog still returns everything).
    final all = homeFilteredRecommendations('zh', null);
    final zh = homeFilteredRecommendations('zh', 'zh');
    final en = homeFilteredRecommendations('zh', 'en');
    expect(all.length, lessThanOrEqualTo(homePickLimit));
    expect(all.length, lessThan(presetFeeds.length));
    expect(zh.every((p) => p.lang == 'zh'), isTrue);
    expect(en.every((p) => p.lang == 'en'), isTrue);
    expect(filterCatalog().length, presetFeeds.length);
    final tech = homeFilteredRecommendations('zh', 'tech');
    expect(tech, isNotEmpty);
    expect(tech.every((p) => p.categoryKey == 'tech'), isTrue);
  });

  test('rss: HTML 403 page gives friendly error, not XmlParserException', () {
    const html = '<!DOCTYPE HTML><html><head><title>403 Forbidden'
        '</title></head><body>denied by IP ACL</body></html>';
    expect(
      () => Rss.parse('https://feed.xyzfm.space/latetalk', html),
      throwsA(isA<RssException>()
          .having((e) => e.toString(), 'msg', isNot(contains('XmlParser')))
          .having((e) => e.toString(), 'msg', contains('RSS'))),
    );
    expect(
      () => Rss.validateResponse(200, 'text/html; charset=utf-8', html),
      throwsA(isA<RssException>()),
    );
    expect(
      () => Rss.validateResponse(403, 'text/html', html),
      throwsA(isA<RssException>()
          .having((e) => e.toString(), 'msg', contains('403'))),
    );
    expect(() => Rss.validateResponse(200, 'application/rss+xml',
        '<?xml version="1.0"?><rss></rss>'), returnsNormally);
  });

  test('rss: damaged XML and non-feed XML friendly errors', () {
    expect(() => Rss.parse('x', '<rss><channel>'),
        throwsA(isA<RssException>()));
    expect(() => Rss.parse('x', '<html></html>'),
        throwsA(isA<RssException>()));
    expect(() => Rss.parse('x', '<?xml version="1.0"?><feed></feed>'),
        throwsA(isA<RssException>()));
    expect(() => Opml.parse('not xml at all <<<'),
        throwsA(isA<RssException>()));
  });
}
