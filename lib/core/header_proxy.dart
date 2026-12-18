import 'dart:async';
import 'dart:io';

/// Loopback header proxy. just_audio_windows ignores request
/// headers (README: unsupported), so signed CDNs that check the
/// issuing UA/Referer (googlevideo, bilivideo) 403 on Windows
/// even though the probe with headers passed. We hand the
/// player a 127.0.0.1 URL and forward Range + track headers
/// upstream ourselves. Local only, random port, token paths.
///
/// Upstream is fetched in bounded 1 MiB Range chunks: googlevideo
/// throttles open-ended/full-file GETs hard (an 11h audiobook
/// never finishes buffering, setAudioSource times out at 20s),
/// while bounded ranges stream at full speed — the same reason
/// yt-dlp uses --http-chunk-size. The player still sees one
/// ordinary 200/206 response with correct Content-Length/Range.
class HeaderProxy {
  HttpServer? _server;
  final _routes = <String, ({Uri uri, Map<String, String> headers})>{};
  int _seq = 0;

  static const chunkBytes = 512 * 1024;

  bool get running => _server != null;

  static bool needsProxy(Uri uri, Map<String, String> headers) =>
      headers.isNotEmpty &&
      (uri.host.contains('googlevideo.com') ||
          uri.host.contains('bilivideo.') ||
          uri.host.contains('akamaized.net'));

  Future<Uri> wrap(Uri uri, Map<String, String> headers) async {
    _server ??= await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..listen(_handle);
    final token = '${++_seq}';
    _routes[token] = (uri: uri, headers: headers);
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
    ({Uri uri, Map<String, String> headers}) route,
    int start,
    int end,
  ) async {
    final up = await client.openUrl('GET', route.uri);
    route.headers.forEach(up.headers.set);
    up.headers.set('range', 'bytes=$start-$end');
    up.headers.set('accept-encoding', 'identity');
    return up.close().timeout(const Duration(seconds: 15));
  }

  Future<void> _serve(
    HttpRequest req,
    ({Uri uri, Map<String, String> headers}) route,
    HttpClient client,
  ) async {
    final want = parseRange(req.headers.value('range'));
    var start = want?.start ?? 0;
    final wantEnd = want?.end;

    // First bounded chunk doubles as the probe: learns total size
    // from Content-Range and surfaces upstream 403/404 as-is.
    // Suffix ranges need total first: ask for byte 0-0.
    var probeStart = start < 0 ? 0 : start;
    var probeEnd = probeStart + (start < 0 ? 0 : chunkBytes - 1);
    if (wantEnd != null && wantEnd < probeEnd) probeEnd = wantEnd;
    var res = await _upstream(client, route, probeStart, probeEnd);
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
    final contentType = res.headers.value('content-type');

    // CRITICAL: Dart HttpResponse buffers output by default; a
    // long audio stream then reaches the player in huge delayed
    // bursts (or not until close) — setAudioSource times out
    // even though upstream is flowing. Stream unbuffered.
    req.response.bufferOutput = false;
    if (res.statusCode == 200 || total == null) {
      // Upstream ignored Range: pass through untouched.
      req.response.statusCode = 200;
      if (contentType != null) {
        req.response.headers.set('content-type', contentType);
      }
      final len = res.headers.contentLength;
      if (len >= 0) req.response.headers.contentLength = len;
      if (req.method == 'HEAD') {
        await res.drain<void>().catchError((_) {});
      } else {
        await req.response.addStream(res);
      }
      await req.response.close();
      return;
    }

    if (start < 0) {
      start = (total + start).clamp(0, total);
      await res.drain<void>().catchError((_) {});
      res = await _upstream(client, route, start, start + chunkBytes - 1);
      if (res.statusCode != 206) {
        req.response.statusCode = res.statusCode;
        await res.drain<void>().catchError((_) {});
        await req.response.close();
        return;
      }
    }
    final end = (wantEnd ?? total - 1).clamp(start, total - 1);
    req.response.statusCode = want == null ? 200 : 206;
    if (contentType != null) {
      req.response.headers.set('content-type', contentType);
    }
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

    var pos = start;
    var current = res;
    while (pos <= end) {
      var got = 0;
      await for (final chunk
          in current.timeout(const Duration(seconds: 25))) {
        got += chunk.length;
        final room = end - pos + 1;
        req.response.add(
          chunk.length <= room ? chunk : chunk.sublist(0, room),
        );
        pos += chunk.length <= room ? chunk.length : room;
        if (pos > end) break;
      }
      await req.response.flush().catchError((_) {});
      if (pos > end) break;
      if (got == 0) break; // upstream stalled/ended early
      final nextEnd = (pos + chunkBytes - 1).clamp(pos, end);
      current = await _upstream(client, route, pos, nextEnd);
      if (current.statusCode != 206) {
        await current.drain<void>().catchError((_) {});
        break;
      }
    }
    await req.response.close();
  }
}

final headerProxy = HeaderProxy();
