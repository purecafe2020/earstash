import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('countdown format rounds up, h:mm:ss past an hour', () {
    expect(formatCountdown(const Duration(minutes: 15)), '15:00');
    expect(formatCountdown(const Duration(minutes: 14, seconds: 59, milliseconds: 200)), '15:00');
    expect(formatCountdown(const Duration(seconds: 61)), '1:01');
    expect(formatCountdown(const Duration(seconds: 9)), '0:09');
    expect(formatCountdown(Duration.zero), '0:00');
    expect(formatCountdown(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });

  test('episode remaining is wall-clock at playback speed', () {
    expect(
        episodeRemainingFor(const Duration(minutes: 30), const Duration(minutes: 10)),
        const Duration(minutes: 20));
    expect(
        episodeRemainingFor(const Duration(minutes: 30), const Duration(minutes: 10), speed: 2),
        const Duration(minutes: 10));
    expect(
        episodeRemainingFor(const Duration(minutes: 30), const Duration(minutes: 31)),
        Duration.zero);
  });

  test('minute timer exposes live remaining, clears on off/after-episode', () {
    final p = PlayerController(Store());
    p.queue = [Track(id: 'ep1', title: 'ep1', uri: 'https://x/ep1.mp3', source: TrackSource.podcast, durationSec: 1800)];
    p.index = 0;
    expect(p.sleepRemaining, isNull);
    p.setSleep(15);
    final r = p.sleepRemaining!;
    expect(r <= const Duration(minutes: 15), isTrue);
    expect(r > const Duration(minutes: 14, seconds: 50), isTrue);
    p.setSleepAfterEpisode(true);
    expect(p.sleepRemaining, isNull);
    // No handler: remaining falls back to track duration.
    expect(p.episodeRemaining, const Duration(minutes: 30));
    p.setSleep(null);
    expect(p.sleepRemaining, isNull);
    expect(p.sleepAfterEpisode, isFalse);
    p.dispose();
  });

  test('sleep_remaining label zh/en', () {
    L.lang = 'zh';
    expect(L.t('sleep_remaining'), '剩 {t}');
    L.lang = 'en';
    expect(L.t('sleep_remaining'), '{t} left');
    L.lang = 'zh';
  });
}
