import 'package:earstash/core/hub.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/podcast_search.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('search wider: more storefronts, bigger cap, browse queries', () {
    expect(PodcastSearch.countriesFor(zh: true).length, greaterThanOrEqualTo(8));
    expect(PodcastSearch.resultLimit, greaterThanOrEqualTo(100));
    expect(browseQueriesZh, contains('有声小说'));
    expect(PodcastSearch.pageSize, 20);
  });

  Store phone() {
    final s = Store();
    s.subscriptions = [
      Subscription(feedUrl: 'https://a/feed.xml', title: 'A'),
    ];
    s.collections = [
      CollectionItem(
          id: 'col:x',
          title: 'x',
          url: 'https://open.spotify.com/episode/1',
          platform: HubPlatform.spotify,
          addedAt: DateTime(2026)),
    ];
    s.progress = {
      't1': Progress(
          trackId: 't1',
          positionSec: 600,
          durationSec: 3600,
          updated: DateTime(2026, 12, 18, 9)),
    };
    return s;
  }

  test('sync code roundtrip merges, progress newest wins, no credentials', () {
    final code = SyncBundle.encode(phone());
    expect(code.startsWith('EAR1.'), isTrue);
    expect(SyncBundle.exportJson(phone()).keys,
        isNot(contains(anyOf('ai', 'interests', 'interestsChosen'))));
    final pc = Store();
    pc.progress = {
      't1': Progress(
          trackId: 't1',
          positionSec: 10,
          durationSec: 3600,
          updated: DateTime(2026, 12, 17)),
    };
    final counts = SyncBundle.mergeInto(pc, SyncBundle.decode('发你了 $code 好'));
    expect(counts['subscriptions'], 1);
    expect(counts['collections'], 1);
    expect(pc.progress['t1']!.positionSec, 600);
    // Re-import is idempotent (union).
    final again = SyncBundle.mergeInto(pc, SyncBundle.decode(code));
    expect(again['subscriptions'], 0);
    expect(pc.subscriptions.length, 1);
  });

  test('bad sync code rejected', () {
    expect(() => SyncBundle.decode('hello'), throwsFormatException);
  });
}
