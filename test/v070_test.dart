import 'package:earstash/core/models.dart';
import 'package:earstash/core/sub_updates.dart';
import 'package:flutter_test/flutter_test.dart';

Episode ep(String guid, [int? day]) => Episode(
      guid: guid,
      title: guid,
      audioUrl: 'https://x/$guid.mp3',
      published: day == null ? null : DateTime.utc(2026, 1, day),
    );

Subscription sub(List<Episode> eps) =>
    Subscription(feedUrl: 'https://x/feed', title: 'S', episodes: eps);

void main() {
  group('EpisodeSort', () {
    test('正序 oldest first, 倒序 newest first, by published date', () {
      final eps = [ep('b', 2), ep('a', 1), ep('c', 3)];
      expect(
          EpisodeSort.sorted(eps, ascending: true).map((e) => e.guid),
          ['a', 'b', 'c']);
      expect(
          EpisodeSort.sorted(eps, ascending: false).map((e) => e.guid),
          ['c', 'b', 'a']);
    });

    test('undated keep feed order after dated, both directions', () {
      final eps = [ep('u1'), ep('b', 2), ep('u2'), ep('a', 1)];
      expect(
          EpisodeSort.sorted(eps, ascending: true).map((e) => e.guid),
          ['a', 'b', 'u1', 'u2']);
      expect(
          EpisodeSort.sorted(eps, ascending: false).map((e) => e.guid),
          ['b', 'a', 'u1', 'u2']);
    });

    test('all-undated: 正序 feed order, 倒序 reversed (chapters)', () {
      final eps = [ep('ch1'), ep('ch2'), ep('ch3')];
      expect(
          EpisodeSort.sorted(eps, ascending: true).map((e) => e.guid),
          ['ch1', 'ch2', 'ch3']);
      expect(
          EpisodeSort.sorted(eps, ascending: false).map((e) => e.guid),
          ['ch3', 'ch2', 'ch1']);
    });

    test('same-date ties keep feed order (stable)', () {
      final eps = [ep('x', 1), ep('y', 1), ep('z', 2)];
      expect(
          EpisodeSort.sorted(eps, ascending: false).map((e) => e.guid),
          ['z', 'x', 'y']);
    });

    test('default keeps feed order; remembered choice wins', () {
      final newestFirst = sub([ep('c', 3), ep('b', 2), ep('a', 1)]);
      expect(EpisodeSort.effectiveAscending(newestFirst), isFalse);
      expect(EpisodeSort.displayed(newestFirst).first.guid, 'c');
      newestFirst.sortAscending = true;
      expect(EpisodeSort.displayed(newestFirst).first.guid, 'a');

      final chapters = sub([ep('ch1'), ep('ch2')]);
      expect(EpisodeSort.effectiveAscending(chapters), isTrue);
    });

    test('queue always chronological: next is next chapter', () {
      final eps = [ep('c', 3), ep('b', 2), ep('a', 1)];
      final q = EpisodeSort.queueFor(eps, eps[1]); // tapped b while 倒序
      expect(q.episodes.map((e) => e.guid), ['a', 'b', 'c']);
      expect(q.episodes[q.index + 1].guid, 'c');
    });
  });

  group('SubUpdates', () {
    final now = DateTime.utc(2026, 12, 21, 9);

    test('first check baselines stored episodes, flags only newer', () {
      final s = sub([ep('a', 1), ep('b', 2)]); // old-version JSON shape
      final found =
          SubUpdates.applyFresh(s, sub([ep('c', 3), ep('b', 2), ep('a', 1)]), now);
      expect(found, 1);
      expect(s.newGuids, {'c'});
      expect(s.newCount, 1);
      expect(s.lastCheckedAt, now);
    });

    test('first fetch with nothing stored flags nothing (OPML)', () {
      final s = sub([]);
      final found = SubUpdates.applyFresh(s, sub([ep('a', 1), ep('b', 2)]), now);
      expect(found, 0);
      expect(s.newCount, 0);
      expect(s.seenGuids, {'a', 'b'});
    });

    test('later checks diff against seen; unplayed new marks persist', () {
      final s = sub([ep('a', 1)]);
      SubUpdates.applyFresh(s, sub([ep('b', 2), ep('a', 1)]), now);
      expect(s.newGuids, {'b'});
      final found = SubUpdates.applyFresh(
          s, sub([ep('c', 3), ep('b', 2), ep('a', 1)]), now);
      expect(found, 1);
      expect(s.newGuids, {'b', 'c'}); // b still unplayed
      expect(SubUpdates.markSeen(s, 'b'), isTrue);
      expect(s.newCount, 1);
      expect(SubUpdates.markSeen(s, 'b'), isFalse);
    });

    test('throttle: due after 6h, force always due', () {
      final s = sub([ep('a', 1)])..lastCheckedAt = now;
      expect(SubUpdates.due(s, now.add(const Duration(hours: 5))), isFalse);
      expect(SubUpdates.due(s, now.add(const Duration(hours: 6))), isTrue);
      expect(SubUpdates.due(s, now, force: true), isTrue);
      expect(SubUpdates.due(sub([]), now), isTrue);
    });

    test('checkAll sequential, skips not-due, failure keeps throttle', () async {
      final order = <String>[];
      final due1 = sub([ep('a', 1)]);
      final notDue = sub([ep('x', 1)])..lastCheckedAt = now;
      final failing = sub([ep('y', 1)]);
      final r = await SubUpdates.checkAll([due1, notDue, failing],
          now: now, fetch: (url) async {
        order.add(url);
        if (order.length == 2) throw Exception('boom');
        return sub([ep('b', 2), ep('a', 1)]);
      });
      expect(order.length, 2); // notDue skipped
      expect(r.checked, 1);
      expect(r.failed, 1);
      expect(r.newEpisodes, 1);
      expect(failing.lastCheckedAt, isNull); // retry next start
    });

    test('JSON round-trip + old JSON back-compat', () {
      final s = sub([ep('a', 1)])
        ..seenGuids = {'a'}
        ..newGuids = {'a'}
        ..newCount = 1
        ..lastCheckedAt = now
        ..sortAscending = true;
      final back = Subscription.fromJson(s.toJson());
      expect(back.seenGuids, {'a'});
      expect(back.newGuids, {'a'});
      expect(back.newCount, 1);
      expect(back.lastCheckedAt, now);
      expect(back.sortAscending, isTrue);

      final old = Subscription.fromJson({
        'feedUrl': 'https://x/feed',
        'title': 'S',
        'episodes': [ep('a', 1).toJson()],
      });
      expect(old.seenGuids, isEmpty);
      expect(old.newCount, 0);
      expect(old.lastCheckedAt, isNull);
      expect(old.sortAscending, isNull);
    });
  });
}
