import 'package:earstash/core/hub.dart';
import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ximalaya jt enclosure unwraps to xmcdn direct', () {
    final u = Uri.parse(
      'https://jt.ximalaya.com//GKw.m4a?channel=rss&jt=https://podcast.xmcdn.com/storages/x/GKw.m4a',
    );
    expect(
      PlaybackProbe.unwrapJt(u).toString(),
      'https://podcast.xmcdn.com/storages/x/GKw.m4a',
    );
  });

  test('probe finalUri is handed to player', () async {
    final r = await PlaybackProbe.resolve(
      Uri.parse(
        'https://jt.ximalaya.com//a.m4a?jt=https://podcast.xmcdn.com/a.m4a',
      ),
      const {},
      probe: (uri, headers) async => AudioProbeResult(
        ok: true,
        statusCode: 206,
        finalUri: Uri.parse('https://podcast.xmcdn.com/a.m4a'),
      ),
    );
    expect(r.uri.host, 'podcast.xmcdn.com');
  });

  test('ximalaya album xml is a public feed, album page closed', () {
    expect(
      LinkResolver.classify('https://www.ximalaya.com/album/113753641.xml'),
      LinkKind.feed,
    );
    expect(
      LinkResolver.classify('https://www.ximalaya.com/album/113753641'),
      LinkKind.closed,
    );
  });

  test('hub platforms and compliant routes', () {
    // Only syncable/playable platforms keep an entry; the rest
    // are hidden (search/collect-jump still works via the box).
    expect(hubPlatforms.map((e) => e.name), [
      '哔哩哔哩 B站',
      '小宇宙',
      'YouTube',
    ]);
    expect(
      classifyHubUrl('https://open.spotify.com/episode/x'),
      HubPlatform.spotify,
    );
    expect(hubInAppPlayable('https://open.spotify.com/episode/x'), isFalse);
    expect(hubInAppPlayable('https://fanqienovel.com/page/1'), isFalse);
    expect(
      hubInAppPlayable('https://www.ximalaya.com/album/113753641.xml'),
      isTrue,
    );
    expect(hubInAppPlayable('https://www.youtube.com/watch?v=abc'), isTrue);
  });

  test('collection item round-trips', () {
    final item = CollectionItem(
      id: 'col:x',
      title: 't',
      url: 'https://open.spotify.com/episode/x',
      platform: HubPlatform.spotify,
      addedAt: DateTime(2026, 12, 18),
    );
    final back = CollectionItem.fromJson(item.toJson());
    expect(back.platform, HubPlatform.spotify);
    expect(back.url, item.url);
  });
}
