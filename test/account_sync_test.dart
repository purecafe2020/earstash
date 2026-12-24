import 'dart:convert';

import 'package:earstash/core/account_sync.dart';
import 'package:earstash/core/hub.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sync JS contracts', () {
    test('bili: login check, fav folders/resources, followings, in-page',
        () {
      final js = biliSyncJs();
      expect(js, contains('/x/web-interface/nav'));
      expect(js, contains('/x/v3/fav/folder/created/list-all'));
      expect(js, contains('/x/v3/fav/resource/list'));
      expect(js, contains('/x/relation/followings'));
      expect(js, contains("credentials:'include'"));
      expect(js, contains('NOT_SIGNED_IN'));
      // Cookie never leaves the page.
      expect(js, isNot(contains('document.cookie')));
    });

    test('xyz: subscription/list with in-page token, never returned', () {
      final js = xyzSyncJs();
      expect(js, contains('web-api.xiaoyuzhoufm.com/v1/subscription/list'));
      expect(js, contains('x-jike-access-token'));
      expect(js, contains('subscribedAt'));
      expect(js, contains('loadMoreKey'));
      expect(js, contains('NOT_SIGNED_IN'));
    });
  });

  group('bili parse + import', () {
    final payload = jsonEncode({
      'mid': 123,
      'folders': [
        {'id': 1001, 'title': '有声小说', 'media_count': 2},
      ],
      'folderVideos': {
        '1001': [
          {
            'bvid': 'BV1abc',
            'title': '第一集',
            'cover': 'https://i0.hdslb.com/x.jpg',
            'duration': 600,
            'upper': {'name': 'UP主甲'},
          },
          {'bvid': 'BV1abc', 'title': '重复', 'upper': {'name': 'UP主甲'}},
          {'title': '无BV'},
        ],
      },
      'followings': [
        {'mid': 456, 'uname': 'UP主乙'},
        {'mid': 456, 'uname': 'UP主乙'},
      ],
      'errors': <String, String>{},
    });

    test('folders to playlists, followings to collections, dedupe', () {
      final store = Store();
      final data = parseBiliSync(payload);
      final r1 = importBiliSync(store, data);
      expect(r1.foldersAdded, 1);
      expect(r1.tracksAdded, 1);
      expect(r1.followingsAdded, 1);
      expect(store.playlists.single.name, 'B站 · 有声小说');
      expect(store.playlists.single.tracks.single.sourceUrl,
          'https://www.bilibili.com/video/BV1abc');
      expect(store.collections.length, 2);
      final r2 = importBiliSync(store, data);
      expect(r2.foldersAdded, 0);
      expect(r2.tracksAdded, 0);
      expect(r2.followingsAdded, 0);
    });

    test('not signed in throws honestly', () {
      expect(() => parseBiliSync('{"error":"NOT_SIGNED_IN"}'),
          throwsA(isA<Exception>()));
    });
  });

  group('xyz parse + import', () {
    test('podcasts to collections, dedupe, playable page', () {
      final store = Store();
      final podcasts = parseXyzSubscriptions(jsonEncode({
        'pages': [
          {
            'data': [
              {
                'pid': 'abc123',
                'title': '故事FM',
                'image': {'picUrl': 'https://image.xyzcdn.net/x.jpg'},
              },
              {'pid': 'abc123', 'title': '故事FM'},
            ],
          },
        ],
      }));
      expect(podcasts.length, 1);
      final r1 = importXyzSync(store, podcasts);
      expect(r1.added, 1);
      expect(store.collections.single.url,
          'https://www.xiaoyuzhoufm.com/podcast/abc123');
      expect(store.collections.single.platform, HubPlatform.xiaoyuzhou);
      expect(hubInAppPlayable(store.collections.single.url), isTrue);
      expect(importXyzSync(store, podcasts).added, 0);
    });

    test('not signed in throws honestly', () {
      expect(() => parseXyzSubscriptions('{"error":"NOT_SIGNED_IN"}'),
          throwsA(isA<Exception>()));
    });
  });

  test('only syncable platforms keep an entry; space pages not playable',
      () {
    // YouTube has no entry: Google blocks embedded-WebView
    // sign-in, so its login/sync was removed (2026-12-24);
    // guest collect/play classification still works.
    expect(hubPlatforms.map((e) => e.platform), [
      HubPlatform.bilibili,
      HubPlatform.xiaoyuzhou,
    ]);
    expect(hubPlatformDisplayName(HubPlatform.youtube), 'YouTube');
    expect(classifyHubUrl('https://www.youtube.com/watch?v=abc'),
        HubPlatform.youtube);
    expect(hubInAppPlayable('https://space.bilibili.com/456'), isFalse);
    expect(
        hubInAppPlayable('https://www.bilibili.com/video/BV1abc'), isTrue);
  });
}
