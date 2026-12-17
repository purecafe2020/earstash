import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/main.dart' as app;
import 'package:earstash/ui/player_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression: Windows now-playing page was a blank '—' when playback
/// failed to start (queue rolled back, page pushed anyway). The page
/// must show loading / error / empty states, playTracks must report
/// failure, and wide windows get centered, width-capped content.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  L.lang = 'zh';
  app.store = Store();
  app.player = PlayerController(
    app.store,
    audioInit: () async => throw StateError('no audio in test'),
  );

  const track = Track(
    id: 't1',
    title: '测试节目',
    subtitle: '测试源',
    uri: 'https://example.com/a.mp3',
    source: TrackSource.podcast,
  );

  test('playTracks failure returns false and rolls back', () async {
    final ok = await app.player.playTracks([track], 0);
    expect(ok, isFalse);
    expect(app.player.current, isNull);
    expect(app.player.loading, isFalse);
    expect(app.player.lastError, isNotNull);
  });

  testWidgets('now-playing empty state is not blank on wide window',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app.player.lastError = null;
    await tester.pumpWidget(
        const MaterialApp(home: PlayerPage()));
    expect(find.text('—'), findsNothing);
    expect(find.text(L.t('no_track')), findsOneWidget);
    expect(find.text(L.t('back')), findsOneWidget);
  });

  testWidgets('now-playing loading state shows track + spinner',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    app.player.loading = true;
    app.player.loadingTrack = track;
    await tester.pumpWidget(
        const MaterialApp(home: PlayerPage()));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('测试节目'), findsOneWidget);
    app.player.loading = false;
    app.player.loadingTrack = null;
  });
}
