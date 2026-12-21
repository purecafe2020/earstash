import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/header_proxy.dart';
import 'package:earstash/core/pacer.dart';

void main() {
  test('proxy chunks upstream into bounded ranges', () async {
    final data = List<int>.generate(2500000, (i) => i % 251);
    final ranges = <String>[];
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream.listen((req) async {
      final range = req.headers.value('range') ?? '';
      ranges.add(range);
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      final a = int.parse(m.group(1)!);
      var b = int.parse(m.group(2)!);
      if (b >= data.length) b = data.length - 1;
      req.response.statusCode = 206;
      req.response.headers.set('content-type', 'audio/mp4');
      req.response.headers
          .set('content-range', 'bytes $a-$b/${data.length}');
      req.response.headers.contentLength = b - a + 1;
      req.response.add(data.sublist(a, b + 1));
      await req.response.close();
    });
    // Unpaced bucket: this test checks chunking, pacing itself
    // is covered in paced_pull_test.dart (2.5MB at playback
    // pace would take ~1min of wall clock).
    final proxy = HeaderProxy(
      pacerFactory: ({required bytesPerSecond, required burstBytes}) =>
          TokenBucketPacer(bytesPerSecond: 1 << 30, burstBytes: 1 << 30),
    );
    final wrapped = await proxy.wrap(
        Uri.parse('http://127.0.0.1:${upstream.port}/vplayback'),
        {'User-Agent': 'YT-UA'});
    expect(wrapped.path, endsWith('.m4a'));
    final client = HttpClient();
    // Open-ended request like Windows MF: must not go upstream as-is.
    final req = await client.getUrl(wrapped);
    req.headers.set('range', 'bytes=0-');
    final res = await req.close();
    expect(res.statusCode, 206);
    expect(res.headers.value('content-range'),
        'bytes 0-${data.length - 1}/${data.length}');
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    expect(body.length, data.length);
    expect(body[1234567], data[1234567]);
    expect(ranges.length, greaterThanOrEqualTo(3));
    for (final r in ranges) {
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(r)!;
      expect(int.parse(m.group(2)!) - int.parse(m.group(1)!),
          lessThan(HeaderProxy.chunkBytes));
    }
    // HEAD answers from first chunk without body.
    final hreq = await client.openUrl('HEAD', wrapped);
    final hres = await hreq.close();
    expect(hres.headers.contentLength, data.length);
    await hres.drain<void>();
    client.close(force: true);
    await upstream.close(force: true);
  });

}
