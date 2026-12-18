import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/often_listened.dart';
import 'package:earstash/core/presets.dart';
import 'package:flutter_test/flutter_test.dart';

Subscription sub(String title, String feed, int eps) => Subscription(
  feedUrl: feed,
  title: title,
  episodes: [
    for (var i = 0; i < eps; i++)
      Episode(
        guid: '$feed-$i',
        title: '$title $i',
        audioUrl: 'https://example.com/$i.mp3',
        durationSec: 1800,
      ),
  ],
);

Progress prog(String id, int sec, DateTime at) =>
    Progress(trackId: id, positionSec: sec, durationSec: 1800, updated: at);

void main() {
  final now = DateTime(2026, 12, 18, 13);

  test('title is exactly 最近在听 / Listening lately', () {
    L.lang = 'zh';
    expect(L.t('often_title'), '最近在听');
    L.lang = 'en';
    expect(L.t('often_title'), 'Listening lately');
    L.lang = 'zh';
  });

  test('habit beats one-off; bare subscription fills below played', () {
    final daily = sub('晚点聊', 'https://example.com/daily', 10);
    final untouched = sub('没听过的订阅', 'https://example.com/new', 5);
    final entries = oftenListened(
      recent: const [],
      progress: {
        for (var i = 0; i < 5; i++)
          'pod:https://example.com/daily-$i': prog(
            'x',
            1500,
            now.subtract(Duration(days: i)),
          ),
        'yt:one': prog('yt:one', 1700, now),
      },
      subscriptions: [untouched, daily],
      now: now,
    );
    expect(entries.first.title, '晚点聊');
    expect(entries.first.episodeCount, 5);
    expect(entries.first.listenedSec, 7500);
    expect(entries.last.title, '没听过的订阅');
    expect(entries.last.played, isFalse);
    expect(
      oftenSubtitle(entries.first, zh: true, now: now),
      contains('听过 5 集'),
    );
    expect(oftenSubtitle(entries.last, zh: true, now: now), contains('已订阅'));
  });

  test('bilibili parts group by collection, youtube by channel', () {
    Track bili(int n) => Track(
      id: 'bili:BV1abc:${100 + n}',
      title: '$n. 《鬼吹灯》有声小说完整版 · 精绝古城0$n',
      subtitle: 'Bilibili · $n/43',
      uri: '',
      source: TrackSource.link,
      sourceUrl: 'https://www.bilibili.com/video/BV1abc?p=$n',
    );
    Track yt(String id, String author) => Track(
      id: 'yt:$id',
      title: 'Audiobook $id',
      subtitle: 'YouTube · $author',
      uri: '',
      source: TrackSource.link,
    );
    final entries = oftenListened(
      recent: [
        bili(3),
        bili(2),
        yt('a', 'Starlit Pages'),
        yt('b', 'Starlit Pages'),
      ],
      progress: {
        'bili:BV1abc:103': prog('x', 1200, now),
        'bili:BV1abc:102': prog('x', 1200, now),
        'yt:a': prog('x', 900, now),
      },
      subscriptions: const [],
      now: now,
    );
    expect(entries.length, 2);
    expect(entries.first.title, '《鬼吹灯》有声小说完整版');
    expect(entries.first.sourceLabel, 'Bilibili');
    expect(entries.first.episodeCount, 2);
    expect(entries.last.title, 'Starlit Pages');
    expect(entries.last.sourceLabel, 'YouTube');
  });

  test('listened feed urls drive featured picks, no questionnaire', () {
    final novel = presetFeeds.firstWhere((p) => p.categoryKey == 'novel');
    final s = Subscription(
      feedUrl: novel.feedUrl,
      title: novel.title,
      episodes: [
        const Episode(guid: 'g1', title: 'ep', audioUrl: 'https://x/1.mp3'),
      ],
    );
    final urls = listenedFeedUrls(
      recent: const [],
      progress: {'pod:g1': prog('pod:g1', 600, now)},
      subscriptions: [s],
    );
    expect(urls, {novel.feedUrl});
    final picks = featuredPicks(
      'zh',
      listenedFeedUrls: urls,
      subscribedFeedUrls: {novel.feedUrl},
    );
    expect(picks.first.categoryKey, 'novel');
    expect(
      pickReason(picks.first, zh: true, listenedFeedUrls: urls),
      '与最近在听同类',
    );
  });

  test('empty history and no subscriptions -> no section', () {
    expect(
      oftenListened(
        recent: const [],
        progress: const {},
        subscriptions: const [],
      ),
      isEmpty,
    );
  });
}
