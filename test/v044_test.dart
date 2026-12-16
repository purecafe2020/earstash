import 'package:earstash/core/link_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('classify: new public platforms', () {
    expect(LinkResolver.classify('https://www.xiaoyuzhoufm.com/episode/68a6546b7357a4b631fe8cd3'),
        LinkKind.publicPage);
    expect(LinkResolver.classify('https://www.xiaoyuzhoufm.com/podcast/61933ace1b4320461e91fd55'),
        LinkKind.publicPage);
    expect(LinkResolver.classify('https://podcasts.apple.com/us/podcast/the-daily/id1200361736?i=1000807408617'),
        LinkKind.applePodcasts);
    expect(LinkResolver.classify('https://www.ximalaya.com/sound/12345'),
        LinkKind.publicPage);
    expect(LinkResolver.classify('https://www.ximalaya.com/album/123'),
        LinkKind.closed);
    expect(LinkResolver.classify('https://open.spotify.com/episode/abc'),
        LinkKind.unsupported);
    expect(LinkResolver.classify('https://www.douyin.com/video/123'),
        LinkKind.unsupported);
    expect(LinkResolver.classify('https://soundcloud.com/a/b'),
        LinkKind.unsupported);
  });

  test('xiaoyuzhou episode og:audio parses', () {
    const html = '<meta property="og:title" content="130: 手机Agent">'
        '<meta property="og:image" content="https://img.example/c.jpg">'
        '<meta property="og:audio" content="https://media.xyzcdn.net/p/ep.mp3">';
    final t = LinkResolver.parsePublicPage(
        'https://www.xiaoyuzhoufm.com/episode/abc', html);
    expect(t, isNotNull);
    expect(t!.uri, 'https://media.xyzcdn.net/p/ep.mp3');
    expect(t.title, contains('手机Agent'));
    expect(t.artwork, 'https://img.example/c.jpg');
  });

  test('xiaoyuzhou podcast page: first public mp3 = latest', () {
    const html = '<meta property="og:title" content="晚点聊 LateTalk">'
        r'{"url":"https://media.xyzcdn.net/6193/latest.mp3"}'
        r'{"url":"https://media.xyzcdn.net/6193/older.mp3"}';
    final t = LinkResolver.parsePublicPage(
        'https://www.xiaoyuzhoufm.com/podcast/6193', html);
    expect(t!.uri, contains('latest.mp3'));
  });

  test('no og:audio -> null (honest refuse, no bypass)', () {
    expect(LinkResolver.parsePublicPage(
        'https://www.ximalaya.com/sound/1', '<html>login</html>'), isNull);
  });

  test('apple lookup episode parses', () {
    const body = '{"resultCount":1,"results":[{"kind":"podcast-episode",'
        '"trackId":1000807408617,"trackName":"Ep title",'
        '"collectionName":"The Daily",'
        '"episodeUrl":"https://example.com/ep.mp3",'
        '"artworkUrl600":"https://img.example/a.jpg"}]}';
    final t = LinkResolver.parseAppleLookup(
        'https://podcasts.apple.com/us/podcast/id1200361736?i=1000807408617',
        body);
    expect(t!.uri, 'https://example.com/ep.mp3');
    expect(t.subtitle, 'The Daily');
    expect(LinkResolver.parseAppleLookup('x', '{"results":[]}'), isNull);
  });
}
