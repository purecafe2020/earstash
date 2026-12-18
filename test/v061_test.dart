import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/player.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('auto-next skips a broken episode, manual next reports', () async {
    final tracks = [
      for (var i = 0; i < 5; i++)
        Track(id: 'ep$i', title: 'ep$i', uri: 'https://x/$i.mp3',
            source: TrackSource.podcast)
    ];
    final p = PlayerController(Store()..autoContinueFeatured = false,
        trackStarter: (t) async {
      if (t.id == 'ep1') throw StateError('boom');
    });
    expect(await p.playTracks(tracks, 0), isTrue);
    await p.next(auto: true);
    expect(p.current!.id, 'ep2');
    expect(p.diagnostics.any((d) => d.contains('auto-next skip')), isTrue);
    p.dispose();
  });
  test('bili part id detection for direct cid resolve', () {
    expect(LinkResolver.isBiliPartId('bili:BV1GJ411x7h7:12345'), isTrue);
    expect(LinkResolver.isBiliPartId('bili:BV1GJ411x7h7'), isFalse);
    expect(LinkResolver.isBiliPartId('yt:abc'), isFalse);
  });
  test('visitorData extraction unescapes', () {
    expect(
        LinkResolver.extractVisitorData(
            r'{"visitorData":"Cgtabc\u003d\u003d"}'),
        'Cgtabc==');
    expect(LinkResolver.extractVisitorData('nope'), isNull);
  });
  test('yt audio ranking prefers low-bitrate mp4', () {
    final ranked = LinkResolver.rankYtAudioFormats([
      {'mimeType': 'audio/mp4; codecs="mp4a.40.2"', 'bitrate': 130677, 'url': 'a', 'itag': 140},
      {'mimeType': 'audio/mp4; codecs="mp4a.40.5"', 'bitrate': 50152, 'url': 'b', 'itag': 139},
      {'mimeType': 'audio/webm; codecs="opus"', 'bitrate': 49496, 'url': 'c', 'itag': 249},
      {'mimeType': 'video/mp4', 'bitrate': 1000, 'url': 'd'},
      {'mimeType': 'audio/mp4', 'bitrate': 50000}, // no url: ciphered
    ]);
    expect(ranked.map((f) => f['itag']), [139, 140, 249]);
  });
}
