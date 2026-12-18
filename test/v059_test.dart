import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/header_proxy.dart';
import 'package:earstash/core/video_search.dart';

void main() {
  test('bilibili type parse keeps full page', () {
    final r = VideoSearch.parseBilibiliType({'code': 0, 'data': {'result': [
      for (var i = 0; i < 20; i++)
        {'bvid': 'BV$i', 'title': 't<em>$i</em>', 'author': 'a', 'pic': '//x/y.jpg', 'duration': '1:00'},
      {'bvid': '', 'title': 'live'},
    ]}});
    expect(r.length, 20);
    expect(r.first.cover, 'https://x/y.jpg');
    expect(r.first.title, 't0');
  });
  test('youtube continuation token extracted', () {
    expect(VideoSearch.youtubeContinuation({'x': {'continuationItemRenderer': {
      'continuationEndpoint': {'continuationCommand': {'token': 'TOK'}}}}}), 'TOK');
    expect(VideoSearch.youtubeContinuation({'x': 1}), isNull);
  });
  test('header proxy forwards UA and Range', () async {
    String? seenUa, seenRange;
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((req) async {
      seenUa = req.headers.value('user-agent');
      seenRange = req.headers.value('range');
      req.response.statusCode = 206;
      req.response.headers.set('content-type', 'audio/mp4');
      req.response.headers.set('content-range', 'bytes 0-3/4');
      req.response.add([1, 2, 3, 4]);
      await req.response.close();
    });
    final proxy = HeaderProxy();
    final wrapped = await proxy.wrap(
        Uri.parse('http://127.0.0.1:${upstream.port}/a.m4a'),
        {'User-Agent': 'YT-UA'});
    final client = HttpClient();
    final req = await client.getUrl(wrapped);
    req.headers.set('range', 'bytes=0-3');
    final res = await req.close();
    expect(res.statusCode, 206);
    expect(await res.fold<int>(0, (a, b) => a + b.length), 4);
    expect(seenUa, 'YT-UA');
    expect(seenRange, 'bytes=0-3');
    client.close(force: true);
    await upstream.close(force: true);
  });
  test('needsProxy only signed CDNs with headers', () {
    expect(HeaderProxy.needsProxy(
        Uri.parse('https://rr.googlevideo.com/x'), {'User-Agent': 'a'}), isTrue);
    expect(HeaderProxy.needsProxy(
        Uri.parse('https://example.com/x.mp3'), {'User-Agent': 'a'}), isFalse);
    expect(HeaderProxy.needsProxy(
        Uri.parse('https://rr.googlevideo.com/x'), {}), isFalse);
  });
}
