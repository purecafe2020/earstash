import 'dart:async';

import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/video_search.dart';
import 'package:earstash/ui/search_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

VideoResult vr(String title, String platform) => VideoResult(
  title: title,
  author: '作者',
  duration: '10:00',
  cover: null,
  url: platform == 'B站'
      ? 'https://www.bilibili.com/video/BV1GJ411x7h7'
      : 'https://www.youtube.com/watch?v=abc',
  platform: platform,
);

void main() {
  testWidgets('aggregate filter chip shows only bilibili, tap plays', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    VideoResult? tapped;
    var podcastCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          initialQuery: '有声小说',
          podcastFetcher: (q) async {
            podcastCalls++;
            return const [
              PodcastSearchResult(
                title: 'Apple Result',
                author: 'A',
                feedUrl: 'https://x/feed',
              ),
            ];
          },
          bilibiliFetcher: (q) async => [vr('B站有声小说结果', 'B站')],
          youtubeFetcher: (q) async => [vr('YouTube Result', 'YouTube')],
          bookFetcher: (q) async => const [],
          onVideoTap: (v) async => tapped = v,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Apple Result'), findsOneWidget);

    // Aggregate results fetched once; the B站 filter chip only
    // filters display, it must not refetch or keep Apple below.
    await tester.tap(find.widgetWithText(ChoiceChip, 'B站').first);
    await tester.pumpAndSettle();
    expect(find.text('B站有声小说结果'), findsOneWidget);
    expect(find.text('Apple Result'), findsNothing);
    expect(find.text('YouTube Result'), findsNothing);
    expect(podcastCalls, 1, reason: 'filter chip must not refetch');

    await tester.tap(find.text('B站有声小说结果'));
    await tester.pumpAndSettle();
    expect(tapped?.platform, 'B站');
  });

  testWidgets('aggregate category loading then youtube error with retry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final gate = Completer<List<VideoResult>>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SearchPage(
          initialQuery: '',
          podcastFetcher: (q) async => const [],
          bilibiliFetcher: (q) async => const [],
          youtubeFetcher: (q) {
            calls++;
            return calls == 1
                ? gate.future
                : Future.value([vr('YT Book', 'YouTube')]);
          },
          bookFetcher: (q) async => const [],
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, '有声小说').first);
    await tester.pump();
    expect(find.textContaining('正在站内搜索'), findsWidgets);
    gate.completeError(Exception('HTTP 403'));
    await tester.pumpAndSettle();
    expect(find.textContaining('搜索失败'), findsWidgets);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('YT Book'), findsOneWidget);
  });
}
