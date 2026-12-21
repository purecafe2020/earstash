import 'dart:async';
import 'dart:io';

import 'pacer.dart';

/// Loopback header proxy. just_audio_windows ignores request
/// headers (README: unsupported), so signed CDNs that check the
/// issuing UA/Referer (googlevideo, bilivideo) 403 on Windows
/// even though the probe with headers passed. We hand the
/// player a 127.0.0.1 URL and forward Range + track headers
/// upstream ourselves. Local only, random port, token paths.
///
/// Upstream is fetched in bounded Range chunks: googlevideo
/// throttles open-ended/full-file GETs hard (an 11h audiobook
/// never finishes buffering, setAudioSource times out at 20s),
/// while bounded ranges are served normally — the same reason
/// yt-dlp uses --http-chunk-size. The player still sees one
/// ordinary 200/206 response with correct Content-Length/Range.
///
/// Delivery (and, via back-pressure, the upstream pull) is
/// playback-paced by a token bucket (see pacer.dart): a burst
/// for fast start/seek, then ~2x the estimated audio bitrate.
/// Pulling chunk after chunk at full speed is exactly the
/// downloader pattern googlevideo throttles / 403s; pacing to
/// listening speed keeps the buffer ahead without tripping it.
class HeaderProxy {
  HeaderProxy({PacerFactory? pacerFactory})
      : _pacerFactory = pacerFactory ?? defaultPacer;

  final PacerFactory _pacerFactory;
  HttpServer? _server;
  final _routes = <String,
      ({Uri uri, Map<String, String> headers, int? durationSec, double speed})>{};
  int _seq = 0;

  /// Stage diagnostics (host/status only, no signed URLs) wired
  /// to the player's diagnostic log — a silent proxy made
  /// just_audio_windows failures undiagnosable on device.
  void Function(String msg)? onDiag;

  static const chunkBytes = 512 * 1024;
  // Smaller later chunks: the next range is only requested
  // after the previous one has been delivered at pace, so a
  // 256KiB chunk bounds each full-speed upstream burst and
  // smooths the pull to the pacer rate.
  static const laterChunkBytes = 256 * 1024;

  bool get running => _server != null;

  static bool needsProxy(Uri uri, Map<String, String> headers) =>
      headers.isNotEmpty && isThrottlingProneHost(uri.host);

  /// [durationSec]/[speed] size the playback pace (total size
  /// is learned from Content-Range per request); unknown
  /// duration falls back to a typical audio bitrate estimate.
  Future<Uri> wrap(Uri uri, Map<String, String> headers,
      {int? durationSec, double speed = 1.0}) async {
    _server ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen(_handle);
    final token = '${++_seq}';
    _routes[token] =
        (uri: uri, headers: headers, durationSec: durationSec, speed: speed);
    if (_routes.length > 16) _routes.remove(_routes.keys.first);
    // .m4a suffix: Windows Media Foundation sniffs by extension
    // when content-type alone is ambiguous.
    return Uri.parse('http://127.0.0.1:${_server!.port}/$token.m4a');
  }

  /// Parse `bytes=start-[end]` / `bytes=-suffix` (pure, tested).
  static ({int start, int? end})? parseRange(String? header) {
    if (header == null) return null;
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
    if (m == null) return null;
    final a = m.group(1)!, b = m.group(2)!;
    if (a.isEmpty && b.isEmpty) return null;
    if (a.isEmpty) return (start: -int.parse(b), end: null); // suffix
    return (start: int.parse(a), end: b.isEmpty ? null : int.parse(b));
  }

  Future<void> _handle(HttpRequest req) async {
    final token = req.uri.pathSegments.firstOrNull?.split('.').first;
    final route = _routes[token];
    if (route == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 30)
      ..autoUncompress = false;
    try {
      await _serve(req, route, client);
    } catch (_) {
      try {
        req.response.statusCode = 502;
        await req.response.close();
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _upstream(
    HttpClient client,
    ({Uri uri, Map<String, String> headers, int? durationSec, double speed}) route,
    int start,
    int end, {
    bool rangeParam = false,
  }) async {
    // googlevideo also honours &range=start-end in the URL —
    // ScreenBridge's verified fallback shape when the Range
    // header form is refused/throttled (403/416/empty).
    var uri = route.uri;
    if (rangeParam) {
      uri = uri.replace(queryParameters: {
        ...uri.queryParameters,
        'range': '$start-$end',
      });
    }
    final up = await client.openUrl('GET', uri);
    route.headers.forEach(up.headers.set);
    if (!rangeParam) up.headers.set('range', 'bytes=$start-$end');
    up.headers.set('accept-encoding', 'identity');
    final res = await up.close().timeout(const Duration(seconds: 15));
    onDiag?.call(
        'proxy ${uri.host} bytes=$start-$end${rangeParam ? ' (param)' : ''} -> ${res.statusCode}');
    return res;
  }

  /// First chunk with one &range= retry on refusal (googlevideo).
  Future<HttpClientResponse> _upstreamRetry(
    HttpClient client,
    ({Uri uri, Map<String, String> headers, int? durationSec, double speed}) route,
    int start,
    int end,
  ) async {
    var res = await _upstream(client, route, start, end);
    if ((res.statusCode == 403 || res.statusCode == 416) &&
        route.uri.host.contains('googlevideo.com')) {
      await res.drain<void>().catchError((_) {});
      res = await _upstream(client, route, start, end, rangeParam: true);
    }
    return res;
  }

  TokenBucketPacer _playbackPacer(
    ({Uri uri, Map<String, String> headers, int? durationSec, double speed})
        route,
    int? totalBytes,
  ) {
    final rate = playbackPaceBytesPerSecond(
      totalBytes: totalBytes,
      durationSec: route.durationSec,
      speed: route.speed,
    );
    onDiag?.call(
        'proxy pace ${rate * 8 ~/ 1000}kbps burst=${playbackBurstBytes ~/ 1024}KiB '
        'total=$totalBytes dur=${route.durationSec} speed=${route.speed}');
    return _pacerFactory(
        bytesPerSecond: rate, burstBytes: playbackBurstBytes);
  }

  Future<void> _serve(
    HttpRequest req,
    ({Uri uri, Map<String, String> headers, int? durationSec, double speed}) route,
    HttpClient client,
  ) async {
    final want = parseRange(req.headers.value('range'));
    var start = want?.start ?? 0;
    final wantEnd = want?.end;

    // First bounded chunk doubles as the probe: learns total size
    // from Content-Range and surfaces upstream 403/404 as-is.
    // Suffix ranges need total first: ask for byte 0-0.
    var probeStart = start < 0 ? 0 : start;
    // HEAD only needs total/type: don't pull a full chunk.
    var probeEnd =
        probeStart + (start < 0 || req.method == 'HEAD' ? 0 : chunkBytes - 1);
    if (wantEnd != null && wantEnd < probeEnd) probeEnd = wantEnd;
    var res = await _upstreamRetry(client, route, probeStart, probeEnd);
    if (res.statusCode != 206 && res.statusCode != 200) {
      req.response.statusCode = res.statusCode;
      await res.drain<void>().catchError((_) {});
      await req.response.close();
      return;
    }
    final cr = res.headers.value('content-range');
    final total = cr == null
        ? null
        : int.tryParse(cr.split('/').last.trim());
    var contentType = res.headers.value('content-type');
    if (contentType == null ||
        contentType.contains('octet-stream') ||
        contentType.contains('text/')) {
      contentType = 'audio/mp4';
    }

    // CRITICAL: Dart HttpResponse buffers output by default; a
    // long audio stream then reaches the player in huge delayed
    // bursts (or not until close) — setAudioSource times out
    // even though upstream is flowing. Stream unbuffered.
    req.response.bufferOutput = false;
    if (res.statusCode == 200 || total == null) {
      // Upstream ignored Range: pass through, still paced —
      // an open-ended full-file pull is the worst pattern of
      // all. HEAD must not drain the whole file upstream; the
      // forced client close in _handle cuts it off.
      req.response.statusCode = 200;
      req.response.headers.set('content-type', contentType);
      final len = res.headers.contentLength;
      if (len >= 0) req.response.headers.contentLength = len;
      if (req.method != 'HEAD') {
        final pacer = _playbackPacer(route, len >= 0 ? len : null);
        var slices = 0;
        await for (final slice
            in paced(res.timeout(const Duration(seconds: 25)), pacer)) {
          req.response.add(slice);
          // Periodic flush = back-pressure: if the player is
          // paused / its buffer is full, we stop pulling.
          if (++slices % 4 == 0) {
            await req.response.flush().catchError((_) {});
          }
        }
      }
      await req.response.close();
      return;
    }

    if (start < 0) {
      start = (total + start).clamp(0, total);
      await res.drain<void>().catchError((_) {});
      res = await _upstreamRetry(client, route, start, start + chunkBytes - 1);
      if (res.statusCode != 206) {
        req.response.statusCode = res.statusCode;
        await res.drain<void>().catchError((_) {});
        await req.response.close();
        return;
      }
    }
    final end = (wantEnd ?? total - 1).clamp(start, total - 1);
    req.response.statusCode = want == null ? 200 : 206;
    req.response.headers.set('content-type', contentType);
    req.response.headers.set('accept-ranges', 'bytes');
    req.response.headers.contentLength = end - start + 1;
    if (want != null) {
      req.response.headers.set('content-range', 'bytes $start-$end/$total');
    }
    if (req.method == 'HEAD') {
      await res.drain<void>().catchError((_) {});
      await req.response.close();
      return;
    }

    // One pacer per player request: a seek opens a new request
    // and earns a fresh burst, so seeking stays instant while
    // steady-state delivery runs at ~2x playback rate. When
    // the bucket is empty we wait inside paced(), which pauses
    // the upstream stream — ahead of the playhead, we stop
    // pulling entirely instead of racing to EOF.
    final pacer = _playbackPacer(route, total);
    var pos = start;
    var current = res;
    while (pos <= end) {
      var got = 0;
      var slices = 0;
      await for (final chunk
          in paced(current.timeout(const Duration(seconds: 25)), pacer)) {
        got += chunk.length;
        final room = end - pos + 1;
        req.response.add(
          chunk.length <= room ? chunk : chunk.sublist(0, room),
        );
        pos += chunk.length <= room ? chunk.length : room;
        if (pos > end) break;
        if (++slices % 4 == 0) {
          await req.response.flush().catchError((_) {});
        }
      }
      await req.response.flush().catchError((_) {});
      if (pos > end) break;
      if (got == 0) break; // upstream stalled/ended early
      final nextEnd = (pos + laterChunkBytes - 1).clamp(pos, end);
      current = await _upstreamRetry(client, route, pos, nextEnd);
      if (current.statusCode != 206) {
        await current.drain<void>().catchError((_) {});
        break;
      }
    }
    await req.response.close();
  }
}

final headerProxy = HeaderProxy();
