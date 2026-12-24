import 'dart:io';

import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('account sync one-row cards', () {
    test('recordSync stores summary + time per platform', () {
      final s = Store();
      s.recordSync('xiaoyuzhou', '订阅播客 +3/10');
      expect(s.lastSyncSummary['xiaoyuzhou'], '订阅播客 +3/10');
      expect(s.lastSyncMs['xiaoyuzhou'], greaterThan(0));
      s.recordSync('bilibili', '收藏夹 +1/2');
      expect(s.lastSyncSummary.length, 2);
    });

    test('login flags + last sync persist in snapshot source', () {
      final src = File('lib/core/store.dart').readAsStringSync();
      expect(src, contains("'biliLoginDone': biliLoginDone"));
      expect(src, contains("'xyzLoginDone': xyzLoginDone"));
      expect(src, contains("'lastSyncSummary': lastSyncSummary"));
      expect(src, contains("'lastSyncMs': lastSyncMs"));
      // YouTube login flag is gone (entry removed 2026-12-24).
      expect(src, isNot(contains('ytLoginDone')));
    });

    test('settings: one card per platform + sync all, no paired rows',
        () {
      final src = File('lib/ui/home.dart').readAsStringSync();
      expect(src, contains('_AccountSyncSection'));
      expect(src, contains('_syncAll'));
      expect(src, contains('onLongPress'));
      // Old paired login+sync tiles are gone.
      expect(src, isNot(contains("title: Text(L.t('yt_sync_title'))")));
      expect(src, isNot(contains("title: Text(L.t('bili_sync_title'))")));
      expect(src, isNot(contains("title: Text(L.t('xyz_sync_title'))")));
      // No YouTube sync card (Google blocks WebView sign-in).
      expect(src, isNot(contains("id: 'youtube'")));
      expect(src, isNot(contains('sync_yt_name')));
    });

    test('i18n keys exist in both languages', () {
      for (final lang in ['zh', 'en']) {
        L.lang = lang;
        for (final k in [
          'sync_all',
          'sync_btn_login',
          'sync_btn_now',
          'sync_relogin',
          'sync_not_logged_in',
          'sync_last',
        ]) {
          expect(L.t(k), isNot(k), reason: '$lang/$k');
        }
      }
      L.lang = 'zh';
    });
  });
}
