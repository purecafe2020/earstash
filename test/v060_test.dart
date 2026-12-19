import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/header_proxy.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/video_search.dart';
import 'package:earstash/core/aggregate.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/main.dart' as app;
import 'package:earstash/ui/search_page.dart';
import 'package:flutter/material.dart';

void main() {
  test('biliParts: multi-part pages all queued', () {
    final parts = LinkResolver.biliParts({
      'bvid': 'BV1xx',
      'title': '鬼吹灯',
      'pic': 'p.jpg',
      'pages': [
        for (var i = 1; i <= 8; i++)
          {'cid': 100 + i, 'page': i, 'part': '第$i集', 'duration': 1200},
      ],
    });
    expect(parts.length, 8);
    expect(parts[7].title, contains('第8集'));
    expect(parts[7].page, 8);
  });

  test('biliParts: ugc_season collection flattens episodes+parts', () {
    final parts = LinkResolver.biliParts({
      'bvid': 'BVfirst',
      'title': '合集',
      'pages': [
        {'cid': 1, 'page': 1, 'part': 'x', 'duration': 1275},
      ],
      'ugc_season': {
        'sections': [
          {
            'title': 's',
            'episodes': [
              {
                'bvid': 'BV1',
                'cid': 11,
                'arc': {'title': '精绝古城', 'duration': 1275, 'pic': 'a.jpg'},
                'pages': [
                  {'cid': 11, 'page': 1, 'part': '上', 'duration': 600},
                  {'cid': 12, 'page': 2, 'part': '下', 'duration': 675},
                ],
              },
              {
                'bvid': 'BV2',
                'cid': 21,
                'arc': {'title': '龙岭迷窟', 'duration': 1300},
              },
              {
                'bvid': 'BV1',
                'cid': 11,
                'arc': {'title': 'dup'},
              },
            ],
          },
        ],
      },
    });
    expect(parts.length, 3);
    expect(parts.map((e) => e.bvid), ['BV1', 'BV1', 'BV2']);
    expect(parts[1].page, 2);
  });

  test('lazy track json roundtrip keeps sourceUrl', () {
    const t = Track(
      id: 'bili:BV:1',
      title: 't',
      uri: '',
      source: TrackSource.link,
      sourceUrl: 'https://www.bilibili.com/video/BV?p=3',
    );
    final back = Track.fromJson(t.toJson());
    expect(back.uri, '');
    expect(back.sourceUrl, contains('p=3'));
  });

  test('parseRange forms', () {
    expect(HeaderProxy.parseRange('bytes=10-')!.start, 10);
    expect(HeaderProxy.parseRange('bytes=10-19')!.end, 19);
    expect(HeaderProxy.parseRange('bytes=-500')!.start, -500);
    expect(HeaderProxy.parseRange(null), isNull);
    expect(HeaderProxy.parseRange('items=0-1'), isNull);
  });

  testWidgets(
    'region order: domestic bili first, overseas yt first; filter works',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      app.store = Store();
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
      Widget page(DiscoverSource src) => MaterialApp(
        home: SearchPage(
          key: UniqueKey(),
          initialQuery: '小说',
          initialSource: src,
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
      app.store.regionMode = RegionMode.domestic;
      await tester.pumpWidget(page(DiscoverSource.all));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Bili Result')).dy,
        lessThan(tester.getTopLeft(find.text('Apple Result')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Apple Result')).dy,
        lessThan(tester.getTopLeft(find.text('YT Result')).dy),
      );
      app.store.regionMode = RegionMode.overseas;
      await tester.pumpWidget(page(DiscoverSource.all));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('YT Result')).dy,
        lessThan(tester.getTopLeft(find.text('Apple Result')).dy),
      );
      expect(
        tester.getTopLeft(find.text('Apple Result')).dy,
        lessThan(tester.getTopLeft(find.text('Bili Result')).dy),
      );
      await tester.pumpWidget(page(DiscoverSource.bilibili));
      await tester.pumpAndSettle();
      expect(find.text('Bili Result'), findsOneWidget);
      expect(find.text('Apple Result'), findsNothing);
      expect(find.text('YT Result'), findsNothing);
      await tester.pumpWidget(page(DiscoverSource.youtube));
      await tester.pumpAndSettle();
      expect(find.text('YT Result'), findsOneWidget);
      expect(find.text('Apple Result'), findsNothing);
      expect(find.text('Bili Result'), findsNothing);
    },
  );
}
