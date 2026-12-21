import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:earstash/core/header_proxy.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/offline_cache.dart';
import 'package:earstash/core/pacer.dart';

/// Playback-paced rate limiting: burst for fast start, then a
/// sustained cap tied to the estimated audio bitrate, so no
/// pull we control (proxy playback, cache-while-play, explicit
/// cache) runs at full speed into CDN throttling / 403s.
class FakeClock {
  DateTime t = DateTime(2026, 1, 1);
  final sleeps = <Duration>[];
  Future<void> sleep(Duration d) async {
    sleeps.add(d);
    t = t.add(d);
  }
}

void main() {
  group('TokenBucketPacer', () {
    test('burst passes instantly, then sustained rate', () async {
      final clock = FakeClock();
      final pacer = TokenBucketPacer(
        bytesPerSecond: 1000,
        burstBytes: 2000,
        now: () => clock.t,
        sleep: clock.sleep,
      );
      await pacer.acquire(2000); // whole burst, no wait
      expect(clock.sleeps, isEmpty);
      expect(pacer.waitFor(500), const Duration(milliseconds: 500));
      await pacer.acquire(500);
      expect(clock.sleeps, [const Duration(milliseconds: 500)]);
      // Bucket empty again: next byte waits its turn.
      expect(pacer.waitFor(1000), const Duration(seconds: 1));
    });

    test('idle refill is capped at burst (pause earns one burst)', () async {
      final clock = FakeClock();
      final pacer = TokenBucketPacer(
        bytesPerSecond: 1000,
        burstBytes: 2000,
        now: () => clock.t,
        sleep: clock.sleep,
      );
      await pacer.acquire(2000);
      clock.t = clock.t.add(const Duration(minutes: 10));
      expect(pacer.waitFor(2000), Duration.zero);
      await pacer.acquire(2000);
      // No unbounded credit from the long idle.
      expect(pacer.waitFor(1000), const Duration(seconds: 1));
    });

    test('oversize request passes on full bucket, goes into debt', () async {
      final clock = FakeClock();
      final pacer = TokenBucketPacer(
        bytesPerSecond: 1000,
        burstBytes: 100,
        now: () => clock.t,
        sleep: clock.sleep,
      );
      await pacer.acquire(250); // > burst: must not deadlock
      expect(clock.sleeps, isEmpty);
      expect(pacer.waitFor(50), const Duration(milliseconds: 200));
    });

    test('ahead of pace = wait (pause when ahead)', () async {
      final clock = FakeClock();
      final pacer = TokenBucketPacer(
        bytesPerSecond: 16000, // 128kbps audio at 1x
        burstBytes: 16000,
        now: () => clock.t,
        sleep: clock.sleep,
      );
      // Simulate 10s of audio pulled instantly via burst+waits:
      // total wait must be ~9s, i.e. average = playback rate.
      for (var i = 0; i < 10; i++) {
        await pacer.acquire(16000);
      }
      final waited = clock.sleeps.fold(Duration.zero, (a, b) => a + b);
      expect(waited, const Duration(seconds: 9));
    });
  });

  group('rate estimates', () {
    // 128kbps for 1h.
    const total128 = 128000 ~/ 8 * 3600;
    test('known total/duration: playback 2x, background 1x', () {
      expect(
        estimatedBitrateBps(totalBytes: total128, durationSec: 3600),
        128000,
      );
      expect(
        playbackPaceBytesPerSecond(totalBytes: total128, durationSec: 3600),
        256000 ~/ 8,
      );
      expect(
        cacheWhilePlayPaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
        ),
        128000 ~/ 8,
      );
      // Background never exceeds the playback pull beside it.
      expect(
        cacheWhilePlayPaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
        ),
        lessThan(
          playbackPaceBytesPerSecond(totalBytes: total128, durationSec: 3600),
        ),
      );
    });

    test('unknown size/duration falls back to 128kbps estimate', () {
      expect(estimatedBitrateBps(), 128000);
      expect(estimatedBitrateBps(totalBytes: total128), 128000);
      expect(estimatedBitrateBps(durationSec: 3600), 128000);
      expect(playbackPaceBytesPerSecond(), 256000 ~/ 8);
      expect(cacheWhilePlayPaceBytesPerSecond(), 128000 ~/ 8);
    });

    test('bad metadata is clamped: floor 256kbps, cap 512kbps at 1x', () {
      // Duration absurdly short -> estimate capped, pace capped.
      expect(
        playbackPaceBytesPerSecond(totalBytes: total128, durationSec: 1),
        512000 ~/ 8,
      );
      // Duration absurdly long -> estimate floored, pace floored
      // so playback still buffers ahead instead of starving.
      expect(
        playbackPaceBytesPerSecond(totalBytes: 1000, durationSec: 360000),
        256000 ~/ 8,
      );
    });

    test('playback speed scales the pace (3x listening not starved)', () {
      expect(
        playbackPaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
          speed: 3,
        ),
        768000 ~/ 8,
      );
      expect(
        cacheWhilePlayPaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
          speed: 2,
        ),
        256000 ~/ 8, // = playback consumption at 2x, never above
      );
      expect(
        playbackPaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
          speed: 0,
        ),
        256000 ~/ 8, // invalid speed treated as 1x
      );
    });

    test('explicit cache: faster but capped, strict on prone CDNs', () {
      expect(
        explicitCachePaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
          host: 'rr1.googlevideo.com',
        ),
        512000 ~/ 8, // 4x estimated
      );
      expect(
        explicitCachePaceBytesPerSecond(
          totalBytes: total128,
          durationSec: 3600,
          host: 'podcast.example.com',
        ),
        2048000 ~/ 8, // 16x estimated
      );
      // Caps bind even for a fat estimate.
      expect(
        explicitCachePaceBytesPerSecond(
          totalBytes: total128 * 100,
          durationSec: 3600,
          host: 'rr1.googlevideo.com',
        ),
        2000000 ~/ 8,
      );
      expect(
        explicitCachePaceBytesPerSecond(
          totalBytes: total128 * 100,
          durationSec: 3600,
          host: 'podcast.example.com',
        ),
        8000000 ~/ 8,
      );
      expect(isThrottlingProneHost('upos.bilivideo.com'), isTrue);
      expect(isThrottlingProneHost('podcast.example.com'), isFalse);
    });
  });

  group('paced stream', () {
    test('slices large chunks, preserves bytes', () async {
      final pacer = TokenBucketPacer(
        bytesPerSecond: 1 << 30,
        burstBytes: 1 << 30,
      );
      final data = List<int>.generate(40000, (i) => i % 251);
      final slices = await paced(Stream.value(data), pacer).toList();
      expect(slices.map((s) => s.length), [
        paceSliceBytes,
        paceSliceBytes,
        40000 - 2 * paceSliceBytes,
      ]);
      expect(slices.expand((s) => s).toList(), data);
    });

    test('shouldContinue false aborts mid-stream', () async {
      final pacer = TokenBucketPacer(
        bytesPerSecond: 1 << 30,
        burstBytes: 1 << 30,
      );
      var checks = 0;
      final stream = paced(
        Stream.fromIterable([
          [1, 2, 3],
          [4, 5, 6],
        ]),
        pacer,
        shouldContinue: () => ++checks <= 2,
      );
      await expectLater(stream.toList(), throwsA(isA<PacingAborted>()));
    });
  });

  test('header proxy delivers at pace after burst', () async {
    final data = List<int>.generate(64 * 1024, (i) => i % 251);
    final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => upstream.close(force: true));
    upstream.listen((req) async {
      final range = req.headers.value('range') ?? '';
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      final a = int.parse(m.group(1)!);
      var b = int.parse(m.group(2)!);
      if (b >= data.length) b = data.length - 1;
      req.response.statusCode = 206;
      req.response.headers.set('content-type', 'audio/mp4');
      req.response.headers.set('content-range', 'bytes $a-$b/${data.length}');
      req.response.headers.contentLength = b - a + 1;
      req.response.add(data.sublist(a, b + 1));
      await req.response.close();
    });
    int? askedRate, askedBurst;
    final proxy = HeaderProxy(
      pacerFactory: ({required bytesPerSecond, required burstBytes}) {
        askedRate = bytesPerSecond;
        askedBurst = burstBytes;
        // Small real bucket so pacing is observable in ~1.5s.
        return TokenBucketPacer(
          bytesPerSecond: 32 * 1024,
          burstBytes: 16 * 1024,
        );
      },
    );
    final wrapped = await proxy.wrap(
      Uri.parse('http://127.0.0.1:${upstream.port}/vplayback'),
      {'User-Agent': 'YT-UA'},
      durationSec: 3600,
    );
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final sw = Stopwatch()..start();
    final req = await client.getUrl(wrapped);
    req.headers.set('range', 'bytes=0-');
    final res = await req.close();
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    sw.stop();
    expect(body, data);
    // Wiring: proxy asked for the playback pace + burst.
    expect(
      askedRate,
      playbackPaceBytesPerSecond(totalBytes: data.length, durationSec: 3600),
    );
    expect(askedBurst, playbackBurstBytes);
    // 64KiB through 16KiB burst + 32KiB/s takes ~1.5s, not instant.
    expect(sw.elapsed, greaterThan(const Duration(milliseconds: 1200)));
  });

  group('offline cache pacing', () {
    Future<({int rate, int burst})> captureRate({
      required String uri,
      required bool background,
    }) async {
      final dir = await Directory.systemTemp.createTemp('earstash-pace-');
      addTearDown(() => dir.delete(recursive: true));
      int? rate, burst;
      final cache = OfflineCache(
        folderPath: dir.path,
        downloader: (u, headers) async => (
          statusCode: 200,
          body: Stream.value([1, 2, 3]),
          contentType: 'audio/mp4',
          contentLength: 128000 ~/ 8 * 3600,
        ),
        pacerFactory: ({required bytesPerSecond, required burstBytes}) {
          rate = bytesPerSecond;
          burst = burstBytes;
          return TokenBucketPacer(bytesPerSecond: 1 << 30, burstBytes: 1 << 30);
        },
      );
      await cache.cacheTrack(
        Track(
          id: 't:$uri:$background',
          title: 'ep',
          uri: uri,
          source: TrackSource.link,
          durationSec: 3600,
        ),
        background: background,
      );
      return (rate: rate!, burst: burst!);
    }

    test('cache-while-play <= playback rate, small burst', () async {
      final r = await captureRate(
        uri: 'https://rr1.googlevideo.com/x',
        background: true,
      );
      expect(r.rate, 128000 ~/ 8);
      expect(r.burst, cacheWhilePlayBurstBytes);
    });

    test('explicit cache faster but capped, strict on googlevideo', () async {
      final prone = await captureRate(
        uri: 'https://rr1.googlevideo.com/x',
        background: false,
      );
      expect(prone.rate, 512000 ~/ 8);
      expect(prone.burst, explicitCacheBurstBytes);
      final plain = await captureRate(
        uri: 'https://podcast.example.com/ep.mp3',
        background: false,
      );
      expect(plain.rate, 2048000 ~/ 8);
    });

    test('abort on track switch deletes partial, caches nothing', () async {
      final dir = await Directory.systemTemp.createTemp('earstash-pace-');
      addTearDown(() => dir.delete(recursive: true));
      final cache = OfflineCache(
        folderPath: dir.path,
        downloader: (u, headers) async => (
          statusCode: 200,
          body: Stream.fromIterable([
            List<int>.filled(100, 1),
            List<int>.filled(100, 2),
          ]),
          contentType: 'audio/mp4',
          contentLength: 200,
        ),
      );
      const track = Track(
        id: 't:abort',
        title: 'ep',
        uri: 'https://rr1.googlevideo.com/x',
        source: TrackSource.link,
        durationSec: 3600,
      );
      var checks = 0;
      await expectLater(
        cache.cacheTrack(
          track,
          background: true,
          shouldContinue: () => ++checks <= 2,
        ),
        throwsA(isA<PacingAborted>()),
      );
      expect(await cache.lookup(track), isNull);
      final leftovers = await dir
          .list()
          .where((e) => e.path.endsWith('.part'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
