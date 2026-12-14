import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression: v0.2.0 Android stuck on splash because AudioService
/// .init() threw before runApp. Init must now fail soft: no throw,
/// initError set, app UI still opens, retry possible.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('audio init failure is captured, not thrown', () async {
    final player = PlayerController(
      Store(),
      audioInit: () async => throw StateError('wrong FlutterEngine'),
    );
    await player.init(); // must not throw
    expect(player.audioReady, isFalse);
    expect(player.initError, contains('wrong FlutterEngine'));
    expect(player.playing, isFalse);
  });

  test('audio init timeout is captured, not hung', () async {
    final player = PlayerController(
      Store(),
      audioInit: () => Future<EarHandler>.delayed(
          const Duration(seconds: 30), () => throw StateError('late')),
    );
    // init() time-boxes at 10s; just verify it returns with an error
    // rather than hanging forever. (Fake-async would be nicer, but the
    // timeout is real time; keep the test honest and bounded.)
    await player.init().timeout(const Duration(seconds: 15));
    expect(player.audioReady, isFalse);
    expect(player.initError, isNotNull);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
