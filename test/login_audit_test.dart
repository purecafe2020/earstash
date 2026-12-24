import 'dart:io';

import 'package:earstash/core/account_sync.dart';
import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/sync.dart';
import 'package:earstash/core/web_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

String read(String p) => File(p).readAsStringSync();

void main() {
  group('login session vs flag (2026-12-23 audit)', () {
    test('sync NOT_SIGNED_IN clears stale flag with guidance', () {
      final home = read('lib/ui/home.dart');
      expect(home, contains("contains('NOT_SIGNED_IN')"));
      expect(home, contains('p.logout()'));
      expect(home, contains('sync_session_expired'));
      for (final lang in ['zh', 'en']) {
        L.lang = lang;
        expect(L.t('sync_session_expired'), isNot('sync_session_expired'));
      }
      L.lang = 'zh';
    });

    test('phone login guidance: SMS/code, QR needs second device', () {
      // Scanning a QR shown on the same phone is impossible.
      expect(read('lib/core/i18n.dart'), contains('另一台设备'));
      final activity = read(
        'android/app/src/main/kotlin/com/lnjianlong/earstash/WebLoginActivity.kt',
      );
      expect(activity, contains('扫码需另一台设备'));
    });

    test('android login page: popups, app schemes, back, cookie flush', () {
      final a = read(
        'android/app/src/main/kotlin/com/lnjianlong/earstash/WebLoginActivity.kt',
      );
      expect(a, contains('setSupportMultipleWindows(true)'));
      expect(a, contains('onCreateWindow'));
      expect(a, contains('shouldOverrideUrlLoading'));
      expect(a, contains('ERR_UNKNOWN_URL_SCHEME'));
      expect(a, contains('canGoBack()'));
      expect(a, contains('setAcceptThirdPartyCookies'));
      final bridge = read(
        'android/app/src/main/kotlin/com/lnjianlong/earstash/WebBridge.kt',
      );
      expect(bridge, contains('setAcceptThirdPartyCookies'));
      expect(bridge, contains('CookieManager.getInstance().flush()'));
      expect(bridge, contains('shouldOverrideUrlLoading'));
    });

    test('youtube login removed, guest bot-check is honest', () {
      // Google blocks embedded-WebView sign-in (device-verified,
      // Firefox UA included): no entry, flag or auth retry, and
      // the guest error must not point at a removed login.
      expect(File('lib/ui/yt_login_page.dart').existsSync(), isFalse);
      expect(File('lib/core/yt_sync.dart').existsSync(), isFalse);
      final resolver = read('lib/core/link_resolver.dart');
      expect(resolver, contains('游客解析被机器人检查拦截'));
      expect(resolver, isNot(contains('登录自己的 YouTube')));
      expect(resolver, isNot(contains('ytLoginDone')));
      final home = read('lib/ui/home.dart');
      expect(home, isNot(contains('YtLoginPage')));
      expect(home, isNot(contains('syncYouTube')));
      expect(read('lib/core/i18n.dart'), isNot(contains('yt_login_')));
    });

    test('webBridgeSupportedFor: windows/android only', () {
      expect(webBridgeSupportedFor(isWindows: true, isAndroid: false), isTrue);
      expect(webBridgeSupportedFor(isWindows: false, isAndroid: true), isTrue);
      expect(
        webBridgeSupportedFor(isWindows: false, isAndroid: false),
        isFalse,
      );
    });
  });

  group('sync truncation is reported, not silent', () {
    test('bili/xyz JS carry truncation notes', () {
      expect(biliSyncJs(), contains('truncated'));
      expect(biliSyncJs(), contains('只同步前50个'));
      expect(xyzSyncJs(), contains('truncated:true'));
    });
  });

  group('data-loss mitigation', () {
    test('store writes atomically with .bak fallback on load', () {
      final store = read('lib/core/store.dart');
      expect(store, contains('.tmp'));
      expect(store, contains('.bak'));
      expect(store, contains('flush: true'));
      expect(store, contains('rename(_file!.path)'));
    });

    test('manifest backup rules include only the store file', () {
      final manifest = read('android/app/src/main/AndroidManifest.xml');
      expect(manifest, contains('android:allowBackup="true"'));
      expect(manifest, contains('@xml/backup_rules'));
      expect(manifest, contains('@xml/data_extraction_rules'));
      expect(
        read('android/app/src/main/res/xml/backup_rules.xml'),
        contains('app_flutter/earstash.json'),
      );
    });

    test('sync code covers subscriptions + settings, merges safely', () {
      final a = Store()
        ..themeMode = 'dark'
        ..language = 'en'
        ..speed = 1.5;
      a.subscriptions.add(
        Subscription(feedUrl: 'https://example.com/feed.xml', title: '示例'),
      );
      a.playlists.add(
        Playlist(
          id: 'p1',
          name: '列表',
          tracks: [
            Track(
              id: 't1',
              title: '曲目',
              uri: '',
              source: TrackSource.link,
              sourceUrl: 'https://www.youtube.com/watch?v=abc',
            ),
          ],
        ),
      );
      final b = Store();
      // Locally created empty playlist has const [] tracks; merging
      // into it must not throw (regression).
      b.playlists.add(Playlist(id: 'p1', name: '列表'));
      final counts = SyncBundle.mergeInto(
        b,
        SyncBundle.decode(SyncBundle.encode(a)),
      );
      expect(counts['subscriptions'], 1);
      expect(b.subscriptions.single.title, '示例');
      expect(b.playlists.single.tracks.single.id, 't1');
      expect(b.themeMode, 'dark');
      expect(b.language, 'en');
      expect(b.speed, 1.5);
    });
  });

  group('fixed android signing', () {
    test('gradle: fixed keystore, no debug fallback for release', () {
      final gradle = read('android/app/build.gradle.kts');
      expect(gradle, contains('signing/earstash.jks'));
      expect(gradle, contains('storeType = "PKCS12"'));
      expect(gradle, contains('keyAlias = "earstash"'));
      expect(gradle, isNot(contains('getByName("debug")')));
      expect(gradle, isNot(contains('key.properties')));
      expect(gradle, contains('Release signing key missing'));
    });

    test('CI fails early without the keystore secret', () {
      final wf = read('.github/workflows/release.yml');
      expect(wf, contains('ANDROID_KEYSTORE_B64 secret is not set'));
      expect(wf, isNot(contains('APK will use debug signing')));
      expect(wf, isNot(contains('ANDROID_KEY_PROPERTIES')));
      expect(wf, contains('github.run_number'));
    });
  });
}
