import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/video_search.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/main.dart' as app;
import 'package:earstash/ui/search_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  app.store = Store();
  app.player = PlayerController(app.store,
      audioInit: () async => throw StateError('no audio in test'));
  test('trackEndedAt: parked at end counts, mid-track does not', () {
    const dur = Duration(minutes: 25, seconds: 15);
    expect(trackEndedAt(dur, dur), isTrue);
    expect(trackEndedAt(dur - const Duration(milliseconds: 500), dur), isTrue);
    expect(trackEndedAt(const Duration(minutes: 10), dur), isFalse);
    // Stalled within last 2s for 3s+ = ended; briefly = not yet.
    expect(
        trackEndedAt(dur - const Duration(seconds: 1), dur,
            stalledFor: const Duration(seconds: 4)),
        isTrue);
    expect(
        trackEndedAt(dur - const Duration(seconds: 1), dur,
            stalledFor: const Duration(seconds: 1)),
        isFalse);
    expect(trackEndedAt(Duration.zero, dur), isFalse);
    expect(trackEndedAt(dur, Duration.zero), isFalse);
  });

  test('youtube queue tracks are lazy and labeled YouTube', () {
    final tracks = youtubeQueueTracks(const [
      VideoResult(
          title: 'Dune',
          author: 'Starlit',
          duration: '11:00:00',
          cover: null,
          url: 'https://youtube.com/watch?v=1',
          platform: 'YouTube'),
      VideoResult(
          title: 'Odyssey',
          author: 'Zibu',
          duration: '10:00:00',
          cover: null,
          url: 'https://youtube.com/watch?v=2',
          platform: 'YouTube'),
    ]);
    expect(tracks.length, 2);
    expect(tracks.first.uri, isEmpty);
    expect(tracks.first.sourceUrl, 'https://youtube.com/watch?v=1');
    expect(tracks.first.subtitle, startsWith('YouTube'));
  });

  testWidgets('search page manual submit records history under its tab',
      (tester) async {
    app.store.searchHistory.clear();
    await tester.pumpWidget(MaterialApp(
      home: SearchPage(
        initialQuery: '鬼吹灯',
        initialSource: DiscoverSource.bilibili,
        bilibiliFetcher: (q) async => const [],
        youtubeFetcher: (q) async => const [],
      ),
    ));
    await tester.pump();
    expect(app.store.searchHistory['bili'], contains('鬼吹灯'));
    // Change keyword inside the page and submit: must stay bili,
    // not fall into want (home then showed no history).
    await tester.enterText(find.byType(TextField).first, '三国演义');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(app.store.searchHistory['bili']!.first, '三国演义');
    expect(app.store.searchHistory['want'], isNull);
    // History chips visible on the search page itself.
    expect(find.text('三国演义'), findsWidgets);
  });
}
