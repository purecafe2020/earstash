import 'package:earstash/core/hub.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('qingting: RSS served as text/html is accepted (body sniff wins)', () {
    const body =
        '<?xml version="1.0"?><rss><channel><title>红楼梦</title></channel></rss>';
    // papi.qingting.fm really returns Content-Type: text/html.
    Rss.validateResponse(200, 'text/html; charset=utf-8', body);
    final sub = Rss.parse(
      'https://papi.qingting.fm/podcast/channels/12132',
      '<?xml version="1.0"?><rss><channel><title>红楼梦</title>'
          '<item><guid>1</guid><title>第1回</title>'
          '<enclosure url="http://vohwod-client-sign.qtfm.cn/m4a/a.m4a?auth_key=6b2dd26c-1-0-x" type="audio/mpeg"/>'
          '</item></channel></rss>',
    );
    expect(sub.episodes.single.audioUrl, startsWith('https://'));
    expect(sub.fetchedAt, isNotNull);
    // Real HTML still rejected.
    expect(
      () => Rss.validateResponse(
        200,
        'text/html',
        '<!doctype html><html></html>',
      ),
      throwsA(isA<RssException>()),
    );
  });

  test('qingting signed expiry + needsRefresh', () {
    // Expiry is a UTC instant; use UTC clocks here. Local-naive times
    // passed on UTC CI but failed east of UTC (2026-12-28 Windows CST).
    final exp = Rss.signedExpiry(
      'https://vohwod-client-sign.qtfm.cn/m4a/a.m4a?auth_key=6b2dd26c-297234-0-abc',
    );
    expect(exp, DateTime.utc(2026, 12, 25, 2, 18, 20));
    Subscription mk(DateTime? fetched, String url) => Subscription(
      feedUrl: 'https://papi.qingting.fm/podcast/channels/12132',
      title: '红楼梦',
      fetchedAt: fetched,
      episodes: [Episode(guid: '1', title: 't', audioUrl: url)],
    );
    const signed =
        'https://vohwod-client-sign.qtfm.cn/m4a/a.m4a?auth_key=6b2dd26c-1-0-x';
    // Fresh fetch, expiry days away: no refresh.
    expect(
      Rss.needsRefresh(
        mk(DateTime.utc(2026, 12, 18, 10), signed),
        now: DateTime.utc(2026, 12, 18, 11),
      ),
      isFalse,
    );
    // After expiry: refresh even if fetched recently.
    expect(
      Rss.needsRefresh(
        mk(DateTime.utc(2026, 12, 25, 2), signed),
        now: DateTime.utc(2026, 12, 25, 3),
      ),
      isTrue,
    );
    // Legacy subscription without fetchedAt: refresh.
    expect(Rss.needsRefresh(mk(null, 'https://x/a.mp3')), isTrue);
    // Old fetch: refresh.
    expect(
      Rss.needsRefresh(
        mk(DateTime.utc(2026, 12, 16), 'https://x/a.mp3'),
        now: DateTime.utc(2026, 12, 18),
      ),
      isTrue,
    );
  });

  test('catalog grew with verified playable sources incl kids', () {
    expect(presetFeeds.length, 97);
    expect(catalogCategories.containsKey('kids'), isTrue);
    expect(filterCatalog(categoryKey: 'kids').length, greaterThanOrEqualTo(2));
    expect(presetFeeds.any((p) => p.feedUrl.contains('78633443')), isTrue);
  });

  test('hub demo: public share text extracts to a feed', () {
    expect(LinkResolver.extractUrl(hubDemoShareText), hubDemoUrl);
    expect(LinkResolver.classify(hubDemoUrl), LinkKind.feed);
    expect(hubInAppPlayable(hubDemoUrl), isTrue);
  });
}
