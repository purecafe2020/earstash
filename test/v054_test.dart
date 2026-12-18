import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression: queue >100 stopped at episode 100 (fixed window,
/// next() hit the window edge). Full list retained, window slides.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<Track> tracks(int n) => [
        for (var i = 0; i < n; i++)
          Track(
              id: 'ep$i',
              title: '第${i + 1}集',
              uri: 'https://x/$i.mp3',
              source: TrackSource.podcast)
      ];

  PlayerController player({Set<String> failIds = const {}}) =>
      PlayerController(Store()..autoContinueFeatured = false, trackStarter: (t) async {
        if (failIds.contains(t.id)) throw StateError('boom');
      });

  test('queueWindow clamps at both ends', () {
    expect(PlayerController.queueWindow(250, 0), (offset: 0, index: 0));
    expect(PlayerController.queueWindow(250, 95), (offset: 85, index: 10));
    expect(PlayerController.queueWindow(250, 249), (offset: 150, index: 99));
    expect(PlayerController.queueWindow(80, 79), (offset: 0, index: 79));
  });

  test('auto-next crosses 100 and keeps going to the end', () async {
    final p = player();
    expect(await p.playTracks(tracks(250), 95), isTrue);
    expect(p.queue.length, 100);
    expect(p.globalIndex, 95);
    for (var i = 96; i < 250; i++) {
      await p.next();
      expect(p.globalIndex, i, reason: 'next to $i');
      expect(p.current!.id, 'ep$i');
      expect(p.queue.length, lessThanOrEqualTo(100));
    }
    expect(p.hasNext, isFalse);
    await p.next(); // end: stays, no crash
    expect(p.globalIndex, 249);
    p.dispose();
  });

  test('previous crosses window edge backwards', () async {
    final p = player();
    await p.playTracks(tracks(250), 150);
    for (var i = 149; i >= 0; i--) {
      await p.previous();
      expect(p.globalIndex, i);
    }
    expect(p.hasPrevious, isFalse);
    p.dispose();
  });

  test('queue jump beyond window + failure rolls window back', () async {
    final p = player(failIds: {'ep200'});
    await p.playTracks(tracks(250), 0);
    await p.playQueueAt(249);
    expect(p.globalIndex, 249);
    expect(p.current!.id, 'ep249');
    await p.playQueueAt(200); // fails
    expect(p.globalIndex, 249);
    expect(p.current!.id, 'ep249');
    expect(p.lastError, isNotNull);
    p.dispose();
  });

  test('playTracks failure restores previous full queue', () async {
    final p = player(failIds: {'ep5'});
    await p.playTracks(tracks(250), 120);
    expect(await p.playTracks(tracks(250), 5), isFalse);
    expect(p.globalIndex, 120);
    expect(p.queueTracks.length, 250);
    p.dispose();
  });
}
