import 'package:earstash/core/link_resolver.dart';
import 'package:earstash/core/web_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('shouldTryYtAuth', () {
    test('bot-check + logged in -> auth retry', () {
      expect(
        LinkResolver.shouldTryYtAuth([
          'VISIONOS: not playable: LOGIN_REQUIRED Sign in to confirm',
        ], true),
        isTrue,
      );
    });

    test('bot-check but not logged in -> no auth (guidance instead)', () {
      expect(
        LinkResolver.shouldTryYtAuth(['IOS: LOGIN_REQUIRED'], false),
        isFalse,
      );
    });

    test('logged in but failure is not bot-check -> no auth', () {
      // Private/paid/region must stay honest errors, never an
      // auth-path bypass attempt.
      expect(
        LinkResolver.shouldTryYtAuth([
          'TVHTML5: not playable: UNPLAYABLE private video',
        ], true),
        isFalse,
      );
      expect(LinkResolver.shouldTryYtAuth(const [], true), isFalse);
    });
  });

  group('ytAuthPlayerJs', () {
    test('carries session in-page: credentials + SAPISIDHASH + client', () {
      final js = LinkResolver.ytAuthPlayerJs('dQw4w9WgXcQ', 'TVHTML5');
      expect(js, contains("credentials:'include'"));
      expect(js, contains('SAPISIDHASH'));
      expect(js, contains('__Secure-3PAPISID'));
      expect(js, contains('crypto.subtle'));
      expect(js, contains("'SHA-1'"));
      expect(js, contains('X-Goog-AuthUser'));
      expect(js, contains('/youtubei/v1/player?prettyPrint=false'));
      // TVHTML5 client id/version ride in headers and body.
      expect(js, contains("'X-Youtube-Client-Name':'7'"));
      expect(js, contains('TVHTML5'));
      expect(js, contains('dQw4w9WgXcQ'));
    });

    test('each auth client builds with its own id', () {
      expect(LinkResolver.ytAuthClientNames, ['TVHTML5', 'MWEB', 'VISIONOS']);
      expect(
        LinkResolver.ytAuthPlayerJs('x', 'MWEB'),
        contains("'X-Youtube-Client-Name':'2'"),
      );
      expect(
        LinkResolver.ytAuthPlayerJs('x', 'VISIONOS'),
        contains("'X-Youtube-Client-Name':'101'"),
      );
    });
  });

  group('android yt login UA', () {
    test('firefox UA, no chrome/wv markers', () {
      // Desktop Chrome UA was blocked by Google in Android
      // WebView (2026-12-23 device screenshot).
      expect(webAndroidYtLoginUa, contains('Firefox/'));
      expect(webAndroidYtLoginUa, contains('Gecko/'));
      expect(webAndroidYtLoginUa, isNot(contains('Chrome/')));
      expect(webAndroidYtLoginUa.toLowerCase(), isNot(contains('wv)')));
    });
  });

  group('webBridgeSupportedFor', () {
    test('windows/android only', () {
      expect(webBridgeSupportedFor(isWindows: true, isAndroid: false), isTrue);
      expect(webBridgeSupportedFor(isWindows: false, isAndroid: true), isTrue);
      expect(
        webBridgeSupportedFor(isWindows: false, isAndroid: false),
        isFalse,
      );
    });
  });
}
