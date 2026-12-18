import 'package:earstash/core/models.dart';
import 'package:earstash/core/presets.dart';
import 'package:earstash/core/rss.dart';
import 'package:flutter_test/flutter_test.dart';

Episode ep(String title, DateTime? d) =>
    Episode(guid: title, title: title, audioUrl: 'https://x/$title', published: d);

void main() {
  test('next episode: newest-first podcast queue becomes chronological', () {
    final eps = [
      ep('E3', DateTime(2026, 12, 3)),
      ep('E2', DateTime(2026, 12, 2)),
      ep('E1', DateTime(2026, 12, 1)),
    ];
    expect(Rss.isNewestFirst(eps), isTrue);
    final q = Rss.chronologicalQueue(eps, 1); // tapped E2
    expect(q.episodes.map((e) => e.title), ['E1', 'E2', 'E3']);
    expect(q.index, 1);
    expect(q.episodes[q.index + 1].title, 'E3'); // 下一集
    expect(q.episodes[q.index - 1].title, 'E1'); // 上一集
  });

  test('next episode: chapter-first audiobook order kept as listed', () {
    final eps = [
      ep('001', DateTime(2023, 10, 14)),
      ep('002', DateTime(2023, 10, 15)),
      ep('003', DateTime(2023, 10, 16)),
    ];
    expect(Rss.isNewestFirst(eps), isFalse);
    final q = Rss.chronologicalQueue(eps, 0);
    expect(q.episodes.map((e) => e.title), ['001', '002', '003']);
    expect(q.index, 0);
  });

  test('next episode: undated feed keeps listed order', () {
    final eps = [ep('01', null), ep('02', null)];
    expect(Rss.isNewestFirst(eps), isFalse);
    expect(Rss.chronologicalQueue(eps, 1).index, 1);
  });

  test('catalog audit: dead Lizhi feed replaced, 80 feeds', () {
    expect(presetFeeds.length, 80);
    expect(presetFeeds.any((p) => p.feedUrl.contains('lizhi.fm')), isFalse);
    expect(
        presetFeeds.any((p) => p.feedUrl.contains('qingting.fm/podcast/channels/10624')),
        isTrue);
  });
}
