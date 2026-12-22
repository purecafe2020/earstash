import 'dart:io';

import 'package:earstash/core/aggregate.dart';
import 'package:earstash/core/hub.dart';
import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/offline_cache.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one box auto-detects keyword / link / RSS / collect-only', () {
    expect(classifyAggregateInput('鬼吹灯').kind, AggregateInputKind.keyword);
    expect(
      classifyAggregateInput('https://www.bilibili.com/video/BV1GJ411x7h7')
          .kind,
      AggregateInputKind.link,
    );
    expect(
      classifyAggregateInput('https://feeds.storyfm.cn/storyfm.xml').kind,
      AggregateInputKind.feed,
    );
    final fanqie = classifyAggregateInput(
      '番茄畅听 https://fanqienovel.com/page/1',
    );
    expect(fanqie.kind, AggregateInputKind.collectOnly);
    expect(fanqie.platform, HubPlatform.fanqie);
    expect(hubPlatformDisplayName(HubPlatform.fanqie), '番茄畅听');
  });

  test('audio-only gate: novel and general douyin rejected', () {
    final novel = classifyAggregateInput('番茄小说 https://fanqienovel.com/page/1');
    expect(novel.kind, AggregateInputKind.rejected);
    expect(novel.reason, 'novel');

    final general = classifyAggregateInput('https://v.douyin.com/abc/');
    expect(general.kind, AggregateInputKind.rejected);
    expect(general.reason, 'general_douyin');

    final jingxuanText = classifyAggregateInput(
      '抖音精选 https://v.douyin.com/abc/',
    );
    expect(jingxuanText.kind, AggregateInputKind.collectOnly);
    expect(jingxuanText.platform, HubPlatform.douyinJingxuan);

    final jingxuanCard = hubImportDecision(
      'https://v.douyin.com/abc/',
      intendedPlatform: HubPlatform.douyinJingxuan,
    );
    expect(jingxuanCard.accepted, isTrue);
    expect(jingxuanCard.platform, HubPlatform.douyinJingxuan);
    expect(hubInAppPlayable('https://v.douyin.com/abc/'), isFalse);

    expect(
      classifyAggregateInput('https://example.com/book.epub').reason,
      'non_audio',
    );
  });

  test('region logic order and manual persistence via sync', () {
    expect(
      aggregateSectionOrder(RegionMode.domestic).first,
      AggregateSection.bilibili,
    );
    expect(
      aggregateSectionOrder(RegionMode.domestic).last,
      AggregateSection.youtube,
    );
    expect(
      aggregateSectionOrder(RegionMode.overseas).first,
      AggregateSection.youtube,
    );
    expect(
      aggregateSectionOrder(RegionMode.overseas).last,
      AggregateSection.bilibili,
    );
    expect(regionModeFrom(null, zh: true), RegionMode.domestic);
    expect(regionModeFrom(null, zh: false), RegionMode.overseas);
    expect(regionModeFrom('overseas', zh: true), RegionMode.overseas);

    final a = Store()..regionMode = RegionMode.overseas;
    final b = Store();
    SyncBundle.mergeInto(b, SyncBundle.decode(SyncBundle.encode(a)));
    expect(b.regionMode, RegionMode.overseas);
  });

  test('official name is 番茄畅听 in UI copy', () {
    L.lang = 'zh';
    expect(L.t('hub_sub'), contains('番茄畅听'));
    expect(L.t('hub_sub'), isNot(contains('番茄听书')));
    // Collect-only platforms have no entry card any more; the
    // official name still applies wherever they are collected.
    expect(hubPlatformDisplayName(HubPlatform.douyinJingxuan), '抖音精选');
    expect(hubPlatformDisplayName(HubPlatform.fanqie), '番茄畅听');
    expect(hubPlatforms.map((e) => e.name), isNot(contains('番茄听书')));
  });

  test('offline cache: download, index in folder, lookup, remove', () async {
    final dir = await Directory.systemTemp.createTemp('earstash-cache-');
    addTearDown(() => dir.delete(recursive: true));
    var downloads = 0;
    OfflineCache cache() => OfflineCache(
      folderPath: dir.path,
      downloader: (uri, headers) async {
        downloads++;
        return (
          statusCode: 200,
          body: Stream.fromIterable([
            [1, 2, 3],
            [4, 5],
          ]),
          contentType: 'audio/mp4',
          contentLength: 5,
        );
      },
    );
    const track = Track(
      id: 'pod:1',
      title: '第一集 / 测试',
      subtitle: '节目',
      uri: 'https://example.com/ep1',
      source: TrackSource.podcast,
      durationSec: 60,
    );
    final item = await cache().cacheTrack(track);
    expect(item.bytes, 5);
    expect(item.fileName, endsWith('.m4a'));
    expect(await File('${dir.path}/${item.fileName}').exists(), isTrue);
    expect(
      await File('${dir.path}/${OfflineCache.indexFileName}').exists(),
      isTrue,
    );

    // A fresh instance on the same folder sees it (folder moved).
    final local = await cache().lookup(track);
    expect(local, isNotNull);
    expect(local!.source, TrackSource.local);
    expect(local.uri, '${dir.path}/${item.fileName}');
    expect(local.id, track.id);

    // Caching again does not re-download.
    await cache().cacheTrack(track);
    expect(downloads, 1);
    expect((await cache().stats()).count, 1);

    await cache().remove(item);
    expect(await cache().lookup(track), isNull);
    expect((await cache().list()), isEmpty);
  });

  test('offline cache refuses lazy/text tracks', () async {
    final dir = await Directory.systemTemp.createTemp('earstash-cache-');
    addTearDown(() => dir.delete(recursive: true));
    final cache = OfflineCache(folderPath: dir.path);
    const lazy = Track(
      id: 'yt:x',
      title: 't',
      uri: '',
      source: TrackSource.link,
      sourceUrl: 'https://youtube.com/watch?v=1',
    );
    expect(() => cache.cacheTrack(lazy), throwsStateError);
    const text = Track(
      id: 'book:1',
      title: 't',
      uri: '',
      source: TrackSource.text,
    );
    expect(() => cache.cacheTrack(text), throwsStateError);
  });
}
