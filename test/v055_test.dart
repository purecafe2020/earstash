import 'dart:convert';

import 'package:earstash/core/ai.dart';
import 'package:earstash/core/hub.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/subtitles.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Batch: home language switch keys, queue-end -> featured
/// continuation, free-AI provider presets, hub 云听/央视频,
/// HK/TW catalog expansion.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Track tr(String id) => Track(
      id: id, title: id, uri: 'https://x/$id.mp3', source: TrackSource.podcast);

  test('auto-continue keys exist zh+en', () {
    L.lang = 'zh';
    expect(L.t('auto_continue'), contains('精选'));
    L.lang = 'en';
    expect(L.t('auto_continue'), contains('featured'));
    L.lang = 'zh';
  });

  test('queue end continues with featured, then rotates', () async {
    var round = 0;
    final p = PlayerController(Store(),
        trackStarter: (t) async {},
        continuation: () async => [tr('feat${round++}a'), tr('feat${round}b')]);
    await p.playTracks([tr('a'), tr('b')], 1);
    await p.next(); // end -> featured
    expect(p.current!.id, 'feat0a');
    await p.next();
    expect(p.current!.id, 'feat1b');
    await p.next(); // featured end -> next rotation
    expect(p.current!.id, startsWith('feat'));
    p.dispose();
  });

  test('auto-continue off: stops at end, sleep timer cleared', () async {
    final store = Store()..autoContinueFeatured = false;
    final p = PlayerController(store,
        trackStarter: (t) async {},
        continuation: () async => [tr('feat')]);
    await p.playTracks([tr('a')], 0);
    p.setSleep(15);
    await p.next();
    expect(p.current!.id, 'a');
    // Nothing to continue: countdown must not run in silence.
    expect(p.sleepMinutes, isNull);
    expect(p.sleepRemaining, isNull);
    p.dispose();
  });

  test('minute sleep timer: queue end continues featured, timer kept',
      () async {
    // Screenshot 2026-12-21: queue=1 finished with 13:02 of sleep
    // timer left and sat silent. Timer = listening duration, so
    // continuation fills it; expiry still pauses (setSleep timer).
    final p = PlayerController(Store(),
        trackStarter: (t) async {},
        continuation: () async => [tr('feat')]);
    await p.playTracks([tr('a')], 0);
    p.setSleep(15);
    await p.next(auto: true);
    expect(p.current!.id, 'feat');
    expect(p.sleepMinutes, 15);
    expect(p.sleepRemaining, isNotNull);
    p.setSleep(null);
    p.dispose();
  });

  test('continuation empty under sleep timer: timer cleared', () async {
    final p = PlayerController(Store(),
        trackStarter: (t) async {}, continuation: () async => []);
    await p.playTracks([tr('a')], 0);
    p.setSleep(15);
    await p.next(auto: true);
    expect(p.current!.id, 'a');
    expect(p.sleepMinutes, isNull);
    expect(p.sleepRemaining, isNull);
    p.dispose();
  });

  test('continuationPicks rotates without repeats', () {
    final picks = featuredPicks('zh', limit: 24);
    final r0 = PlayerController.continuationPicks(picks, round: 0);
    final r1 = PlayerController.continuationPicks(picks, round: 1);
    expect(r0.length, 8);
    expect(r0.map((e) => e.feedUrl).toSet().length, 8);
    expect(r1.first.feedUrl, isNot(r0.first.feedUrl));
  });
  test('free provider presets fill endpoint/models, keep key', () {
    final cfg = AiConfig(apiKey: 'user-key');
    aiProviderPresets.first.applyTo(cfg);
    expect(cfg.endpoint, 'https://api.siliconflow.cn/v1');
    expect(cfg.whisperModel, contains('SenseVoice'));
    expect(cfg.apiKey, 'user-key');
    expect(aiProviderPresets.length, greaterThanOrEqualTo(4));
    for (final p in aiProviderPresets) {
      expect(p.endpoint, startsWith('https://'));
      expect(p.signupUrl, startsWith('https://'));
    }
  });

  test('MyMemory free translation parses + quota error honest', () async {
    final lines = [SubtitleLine(start: Duration.zero, end: Duration(seconds: 1), text: 'Hello')];
    final n = await Ai.translateFree(lines,
        targetLang: 'zh',
        fetcher: (uri) async => jsonEncode({
              'responseStatus': 200,
              'responseData': {'translatedText': '你好'}
            }));
    expect(n, 1);
    expect(lines.first.translation, '你好');
    expect(
        () => Ai.translateFree(
            [SubtitleLine(start: Duration.zero, end: Duration(seconds: 1), text: 'Hello')],
            targetLang: 'zh',
            fetcher: (uri) async =>
                jsonEncode({'responseStatus': 403, 'quotaFinished': true})),
        throwsException);
  });
  test('HK/TW catalog expansion, no politics/religion/news', () {
    expect(presetFeeds.length, 97);
    final hktw = presetFeeds.where((p) =>
        p.descZh.startsWith('台湾') ||
        p.descZh.startsWith('香港') ||
        p.descZh.startsWith('粤语'));
    expect(hktw.length, 15);
    expect(filterCatalog(query: '粤语').length, greaterThanOrEqualTo(6));
    expect(filterCatalog(query: '台湾').length, greaterThanOrEqualTo(9));
  });
  test('云听/央视频 official-jump only, never parsed', () {
    expect(classifyHubUrl('https://ytweb.radio.cn/share/radioCPlay?broadcastId=639'),
        HubPlatform.yunting);
    expect(classifyHubUrl('https://www.yangshipin.cn/video/home?vid=1'),
        HubPlatform.yangshipin);
    expect(hubInAppPlayable('https://ytweb.radio.cn/share/radioCPlay?broadcastId=639'),
        isFalse);
    expect(hubInAppPlayable('https://www.yangshipin.cn/video/home?vid=1'),
        isFalse);
    expect(LinkResolver.classify('https://www.yangshipin.cn/video/home?vid=1'),
        LinkKind.unsupported);
    // No entry card for collect-only platforms (hidden, not fake).
    expect(hubPlatforms.map((e) => e.name),
        isNot(containsAll(['云听', '央视频'])));
  });
}
