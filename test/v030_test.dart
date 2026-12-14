import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('link classifier', () {
    test('bilibili routes', () {
      expect(LinkResolver.classify('https://www.bilibili.com/video/BV1xx411c7mD'),
          LinkKind.bilibili);
      expect(LinkResolver.classify('https://b23.tv/abc123'), LinkKind.bilibili);
      expect(LinkResolver.classify('BV1xx411c7mD'), LinkKind.bilibili);
      expect(LinkResolver.classify('【分享】https://www.bilibili.com/video/BV1xx411c7mD?p=2'),
          LinkKind.bilibili);
    });
    test('youtube routes', () {
      expect(LinkResolver.classify('https://youtu.be/4pyZXbF-IYU'),
          LinkKind.youtube);
      expect(LinkResolver.classify('https://www.youtube.com/watch?v=gH_NIUqOJOs'),
          LinkKind.youtube);
      expect(LinkResolver.classify('https://www.youtube.com/shorts/abcDEF123_-'),
          LinkKind.youtube);
    });
    test('feed / direct / closed / unsupported', () {
      expect(LinkResolver.classify('https://rss.art19.com/the-daily'),
          LinkKind.feed);
      expect(LinkResolver.classify('https://feed.xyzfm.space/xyz'),
          LinkKind.feed);
      expect(LinkResolver.classify('https://example.com/ep1.mp3'),
          LinkKind.directAudio);
      expect(LinkResolver.classify('https://www.ximalaya.com/album/123'),
          LinkKind.closed);
      expect(LinkResolver.classify('https://example.com/page'),
          LinkKind.unsupported);
      expect(LinkResolver.classify('hello'), LinkKind.unsupported);
    });
    test('yt id extraction', () {
      expect(LinkResolver.ytVideoId('https://youtu.be/4pyZXbF-IYU?si=x'),
          '4pyZXbF-IYU');
      expect(LinkResolver.ytVideoId('https://www.youtube.com/watch?v=gH_NIUqOJOs&t=3'),
          'gH_NIUqOJOs');
      expect(LinkResolver.ytVideoId('https://www.youtube.com/shorts/abcDEF123_-'),
          'abcDEF123_-');
    });
  });

  group('wbi signing', () {
    test('mixin key length 32', () {
      final k = LinkResolver.wbiMixinKey(
          '7cd084941338484aae1ad9425b84077c', '4932caff0ff746eab6f01bf08b70ac45');
      expect(k.length, 32);
    });
    test('sign adds wts + w_rid, filters chars', () {
      final s = LinkResolver.wbiSign({'bvid': 'BV1xx411c7mD', 'cid': 123},
          'a' * 32, wtsSeconds: 1700000000);
      expect(s['wts'], '1700000000');
      expect(s['w_rid']!.length, 32);
    });
  });

  group('updater', () {
    test('version compare', () {
      expect(Updater.isNewer('v0.3.1', '0.3.0'), isTrue);
      expect(Updater.isNewer('v0.3.0', '0.3.0'), isFalse);
      expect(Updater.isNewer('v0.2.9', '0.3.0'), isFalse);
      expect(Updater.versionNumber('v1.2.3+4'), 10203);
    });
    test('asset picker per platform', () {
      final assets = [
        {'name': 'earstash-windows-v0.3.0.zip', 'browser_download_url': 'w'},
        {'name': 'earstash-android-v0.3.0.apk', 'browser_download_url': 'a'},
        {'name': 'SHA256SUMS.txt', 'browser_download_url': 's'},
      ];
      expect(Updater.pickAsset(assets, true)?['browser_download_url'], 'a');
      expect(Updater.pickAsset(assets, false)?['browser_download_url'], 'w');
      expect(Updater.pickAsset(const [], true), isNull);
    });
  });

  group('presets', () {
    test('all preset feeds well-formed, zh+en present', () {
      expect(presetFeeds.length, greaterThanOrEqualTo(6));
      expect(presetFeeds.any((p) => p.lang == 'zh'), isTrue);
      expect(presetFeeds.any((p) => p.lang == 'en'), isTrue);
      for (final p in presetFeeds) {
        expect(p.feedUrl, startsWith('https://'));
        expect(LinkResolver.classify(p.feedUrl), LinkKind.feed,
            reason: p.title);
      }
    });
  });
}
