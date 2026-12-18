import 'dart:async';
import 'dart:io';

/// Loopback header proxy. just_audio_windows ignores request
/// headers (README: unsupported), so signed CDNs that check the
/// issuing UA/Referer (googlevideo, bilivideo) 403 on Windows
/// even though the probe with headers passed. We hand the
/// player a 127.0.0.1 URL and forward Range + track headers
/// upstream ourselves. Local only, random port, token paths.
class HeaderProxy {
  HttpServer? _server;
  final _routes = <String, ({Uri uri, Map<String, String> headers})>{};
  int _seq = 0;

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
    return Uri.parse('http://127.0.0.1:${_server!.port}/$token');
  }

  Future<void> _handle(HttpRequest req) async {
    final route = _routes[req.uri.pathSegments.firstOrNull];
    if (route == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final client = HttpClient();
    try {
      final up = await client.openUrl(req.method, route.uri);
      route.headers.forEach(up.headers.set);
      final range = req.headers.value('range');
      if (range != null) up.headers.set('range', range);
      final res = await up.close();
      req.response.statusCode = res.statusCode;
      for (final name in const [
        'content-type',
        'content-length',
        'content-range',
        'accept-ranges',
      ]) {
        final v = res.headers.value(name);
        if (v != null) req.response.headers.set(name, v);
      }
      if (req.method == 'HEAD') {
        await res.drain<void>();
        await req.response.close();
      } else {
        await req.response.addStream(res);
        await req.response.close();
      }
    } catch (_) {
      try {
        req.response.statusCode = 502;
        await req.response.close();
      } catch (_) {}
    } finally {
      client.close(force: true);
    }
  }
}

final headerProxy = HeaderProxy();
