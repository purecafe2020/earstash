import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('filter: all=50, never fewer than zh/en subsets', () {
    final all = homeFilteredRecommendations('zh', null);
    final zh = homeFilteredRecommendations('zh', 'zh');
    final en = homeFilteredRecommendations('zh', 'en');
    expect(all.length, presetFeeds.length);
    expect(all.length, 50);
    expect(zh.length, 16);
    expect(en.length, 34);
    expect(all.length, greaterThan(zh.length));
    expect(all.length, greaterThan(en.length));
    expect(zh.length + en.length, all.length);
    // Category filter is a true subset of all.
    final tech = homeFilteredRecommendations('zh', 'tech');
    expect(tech, isNotEmpty);
    expect(tech.every((p) => p.categoryKey == 'tech'), isTrue);
    expect(tech.length, lessThan(all.length));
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
