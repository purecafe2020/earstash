import 'package:earstash/core/aggregate.dart';
import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/sync.dart';
import 'package:earstash/core/video_search.dart';
import 'package:earstash/main.dart' as app;
import 'package:earstash/ui/search_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dropdown options: domestic vs overseas, aggregate first', () {
    final domestic = searchSourceOptions(RegionMode.domestic);
    expect(domestic.first, SearchSource.aggregate);
    expect(
      domestic.map((s) => searchSourceLabel(s, zh: true)),
      containsAll(['聚合', 'B站', '小宇宙', '云听', '番茄畅听']),
    );
    final overseas = searchSourceOptions(RegionMode.overseas);
    expect(overseas.first, SearchSource.aggregate);
    expect(
      overseas.map((s) => searchSourceLabel(s, zh: false)),
      containsAll(['All', 'YouTube', 'Spotify', 'Apple Podcasts']),
    );
    // A source from the other region falls back to aggregate.
    expect(
      searchSourceFrom('youtube', RegionMode.domestic),
      SearchSource.aggregate,
    );
    expect(
      searchSourceFrom('fanqie', RegionMode.domestic),
      SearchSource.fanqie,
    );
  });

  test('official-only sources jump officially, never parse', () {
    for (final s in [
      SearchSource.yunting,
      SearchSource.fanqie,
      SearchSource.douyinJingxuan,
      SearchSource.spotify,
    ]) {
      expect(searchSourceOfficialOnly(s), isTrue, reason: '$s');
      expect(searchSourceSection(s), isNull);
      expect(searchSourceOfficialUrl(s, '鬼吹灯'), startsWith('https://'));
    }
    expect(
      searchSourceOfficialUrl(SearchSource.spotify, 'a b'),
      'https://open.spotify.com/search/a%20b',
    );
    expect(searchSourceOfficialOnly(SearchSource.bilibili), isFalse);
    expect(
      searchSourceSection(SearchSource.bilibili),
      AggregateSection.bilibili,
    );
    expect(
      searchSourceSection(SearchSource.applePodcasts),
      AggregateSection.podcast,
    );
  });

  test('podcast rows narrow to picked source', () {
    expect(
      podcastResultMatchesSource(
        SearchSource.xiaoyuzhou,
        feedUrl: 'https://feed.xyzfm.space/abc',
        resultSource: 'gpodder',
      ),
      isTrue,
    );
    expect(
      podcastResultMatchesSource(
        SearchSource.xiaoyuzhou,
        feedUrl: 'https://example.com/feed',
        resultSource: 'Apple Podcasts',
      ),
      isFalse,
    );
    expect(
      podcastResultMatchesSource(
        SearchSource.applePodcasts,
        feedUrl: 'https://example.com/feed',
        resultSource: 'Apple Podcasts',
      ),
      isTrue,
    );
  });

  test('source remembered per region and synced', () {
    final a = Store()
      ..setSearchSource(RegionMode.domestic, SearchSource.fanqie)
      ..setSearchSource(RegionMode.overseas, SearchSource.spotify);
    final b = Store();
    SyncBundle.mergeInto(b, SyncBundle.decode(SyncBundle.encode(a)));
    expect(b.searchSourceFor(RegionMode.domestic), SearchSource.fanqie);
    expect(b.searchSourceFor(RegionMode.overseas), SearchSource.spotify);
  });

  test('button says 搜索/Search, not 想听', () {
    L.lang = 'zh';
    expect(L.t('go'), '搜索');
    expect(L.t('aggregate_hint'), isNot(contains('想听')));
    L.lang = 'en';
    expect(L.t('go'), 'Search');
    L.lang = 'zh';
  });

  testWidgets('dropdown scopes search; official source shows jump card', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app.store = Store()..regionMode = RegionMode.domestic;
    L.lang = 'zh';
    VideoResult vr(String t, String pf) => VideoResult(
      title: t,
      author: 'a',
      duration: '1:00',
      cover: null,
      url: pf == 'B站'
          ? 'https://www.bilibili.com/video/BV1GJ411x7h7'
          : 'https://www.youtube.com/watch?v=abc',
      platform: pf,
    );
    Widget page(SearchSource src) => MaterialApp(
      home: SearchPage(
        key: UniqueKey(),
        initialQuery: '小说',
        initialSearchSource: src,
        podcastFetcher: (q) async => const [
          PodcastSearchResult(
            title: 'Apple Result',
            author: 'A',
            feedUrl: 'https://x/f',
          ),
        ],
        bilibiliFetcher: (q) async => [vr('Bili Result', 'B站')],
        youtubeFetcher: (q) async => [vr('YT Result', 'YouTube')],
        bookFetcher: (q) async => const [],
      ),
    );

    await tester.pumpWidget(page(SearchSource.aggregate));
    await tester.pumpAndSettle();
    expect(find.text('聚合'), findsOneWidget);
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('Bili Result'), findsOneWidget);
    expect(find.text('YT Result'), findsOneWidget);

    // Pick B站 from the dropdown at the right end of the box.
    await tester.tap(find.text('聚合'));
    await tester.pumpAndSettle();
    expect(find.text('小宇宙'), findsOneWidget);
    expect(find.text('番茄畅听'), findsOneWidget);
    await tester.tap(find.text('B站').last);
    await tester.pumpAndSettle();
    expect(find.text('Bili Result'), findsOneWidget);
    expect(find.text('YT Result'), findsNothing);
    expect(find.text('Apple Result'), findsNothing);
    expect(
      app.store.searchSourceFor(RegionMode.domestic),
      SearchSource.bilibili,
    );

    await tester.pumpWidget(page(SearchSource.fanqie));
    await tester.pumpAndSettle();
    expect(find.text('打开官方搜索'), findsOneWidget);
    expect(find.text('Bili Result'), findsNothing);
  });
}
