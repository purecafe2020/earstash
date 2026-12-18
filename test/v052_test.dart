import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PlayerController playerOn(String id) {
    final p = PlayerController(Store());
    p.queue = [Track(id: id, title: id, uri: 'https://x/$id.mp3', source: TrackSource.podcast)];
    p.index = 0;
    return p;
  }

  test('播完本集 consumes once for the episode it was set on', () {
    final p = playerOn('ep1');
    p.setSleepAfterEpisode(true);
    expect(p.sleepAfterEpisode, isTrue);
    expect(p.consumeSleepAfterEpisode('ep2'), isFalse);
    expect(p.sleepAfterEpisode, isTrue);
    expect(p.consumeSleepAfterEpisode('ep1'), isTrue);
    expect(p.sleepAfterEpisode, isFalse);
    expect(p.consumeSleepAfterEpisode('ep1'), isFalse);
  });

  test('播完本集 and minute timer are mutually exclusive', () {
    final p = playerOn('ep1');
    p.setSleep(30);
    p.setSleepAfterEpisode(true);
    expect(p.sleepMinutes, isNull);
    p.setSleep(15);
    expect(p.sleepAfterEpisode, isFalse);
    expect(p.sleepMinutes, 15);
    p.setSleep(null);
    expect(p.sleepMinutes, isNull);
  });

  test('sleep_after_episode label zh/en', () {
    L.lang = 'zh';
    expect(L.t('sleep_after_episode'), '播完本集');
    L.lang = 'en';
    expect(L.t('sleep_after_episode'), 'End of episode');
    L.lang = 'zh';
  });
}
