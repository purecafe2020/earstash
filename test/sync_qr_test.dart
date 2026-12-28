import 'dart:io';
import 'dart:math';

import 'package:earstash/core/i18n.dart';
import 'package:earstash/core/models.dart';
import 'package:earstash/core/store.dart';
import 'package:earstash/core/sync.dart';
import 'package:earstash/ui/sync_qr.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Store _smallStore() {
  final s = Store();
  s.subscriptions.add(
    Subscription(
      feedUrl: 'https://example.com/feed.xml',
      title: '示例节目',
      artwork: 'https://example.com/cover.jpg',
      description: '一个示例播客',
    ),
  );
  s.playlists.add(
    Playlist(
      id: 'p1',
      name: '我的播单',
      tracks: [
        const Track(
          id: 't1',
          title: '第一集',
          uri: 'https://example.com/1.mp3',
          artwork: 'https://example.com/t1.jpg',
          source: TrackSource.podcast,
        ),
      ],
    ),
  );
  s.progress['t1'] = Progress(
    trackId: 't1',
    positionSec: 42,
    durationSec: 600,
    updated: DateTime(2026, 12, 28),
  );
  return s;
}

void main() {
  group('sync code QR payload', () {
    test('small library: full code fits, not compact, round-trips', () {
      final payload = SyncBundle.qrPayload(_smallStore());
      expect(payload.image, isNotNull);
      expect(payload.compact, isFalse);
      expect(payload.code, payload.fullCode);
      expect(payload.image!.moduleCount, greaterThan(21));
      final into = Store();
      final counts = SyncBundle.mergeInto(
        into,
        SyncBundle.decode(payload.code),
      );
      expect(counts['subscriptions'], 1);
      expect(counts['playlists'], 1);
      expect(into.progress['t1']?.positionSec, 42);
      expect(into.subscriptions.single.artwork, isNotNull);
    });

    test('long feed metadata: compact QR fits and is labelled', () {
      final s = _smallStore();
      // Incompressible-ish descriptions/artwork push the full
      // code past scannable density; compact drops only those.
      final rnd = Random(7);
      for (var i = 0; i < 12; i++) {
        s.subscriptions.add(
          Subscription(
            feedUrl: 'https://example.com/feed$i.xml',
            title: '节目$i',
            artwork:
                'https://cdn.example.com/${List.generate(60, (_) => rnd.nextInt(36).toRadixString(36)).join()}.jpg',
            description: List.generate(
              400,
              (_) => rnd.nextInt(36).toRadixString(36),
            ).join(),
          ),
        );
      }
      final payload = SyncBundle.qrPayload(s);
      expect(payload.image, isNotNull);
      expect(payload.compact, isTrue);
      expect(payload.code.length, lessThan(payload.fullCode.length));
      final into = Store();
      final counts = SyncBundle.mergeInto(
        into,
        SyncBundle.decode(payload.code),
      );
      expect(counts['subscriptions'], 13);
      expect(counts['playlists'], 1);
      expect(into.progress['t1']?.positionSec, 42);
      // Compact keeps feed URL + title, drops artwork/description.
      expect(into.subscriptions.first.title, '示例节目');
      expect(into.subscriptions.first.artwork, isNull);
      expect(into.subscriptions.first.description, isNull);
      // Full code (copy button) still carries everything.
      final full = SyncBundle.decode(payload.fullCode);
      expect((full['subscriptions'] as List).first['artwork'], isNotNull);
    });

    test('huge library: no fake QR, full code still copyable', () {
      final s = Store();
      final rnd = Random(11);
      for (var i = 0; i < 120; i++) {
        s.subscriptions.add(
          Subscription(
            feedUrl:
                'https://example.com/${List.generate(40, (_) => rnd.nextInt(36).toRadixString(36)).join()}/feed.xml',
            title: '节目$i',
          ),
        );
      }
      final payload = SyncBundle.qrPayload(s);
      expect(payload.image, isNull);
      expect(payload.code, payload.fullCode);
      expect(SyncBundle.decode(payload.fullCode)['v'], 1);
    });

    test('qrImageFor rejects over-long input instead of throwing', () {
      expect(SyncBundle.qrImageFor('EAR1.short'), isNotNull);
      expect(SyncBundle.qrImageFor('x' * 5000), isNull);
    });
  });

  group('account sync status visibility', () {
    test('failure recorded, success and relogin clear it', () {
      final s = Store();
      s.recordSync('bilibili', '收藏夹 +1/2');
      expect(s.lastSyncError, isEmpty);
      s.recordSyncFailure('bilibili', 'Exception: network down');
      expect(s.lastSyncError['bilibili'], contains('network down'));
      expect(s.lastSyncErrorMs['bilibili'], greaterThan(0));
      // Previous success is kept for the card's second line.
      expect(s.lastSyncSummary['bilibili'], '收藏夹 +1/2');
      s.recordSync('bilibili', '收藏夹 +2/2');
      expect(s.lastSyncError, isEmpty);
      expect(s.lastSyncErrorMs, isEmpty);
      s.recordSyncFailure('xiaoyuzhou', 'x' * 300);
      expect(s.lastSyncError['xiaoyuzhou']!.length, lessThanOrEqualTo(121));
      s.clearSyncFailure('xiaoyuzhou');
      expect(s.lastSyncError, isEmpty);
    });

    test('failure state persists in snapshot source', () {
      final src = File('lib/core/store.dart').readAsStringSync();
      expect(src, contains("'lastSyncError': lastSyncError"));
      expect(src, contains("'lastSyncErrorMs': lastSyncErrorMs"));
      final home = File('lib/ui/home.dart').readAsStringSync();
      expect(home, contains('recordSyncFailure(p.id, e)'));
      expect(home, contains("'sync_last_failed'"));
      expect(home, contains("'sync_qr_btn'"));
      // Paste import entry stays alongside the QR.
      expect(home, contains("'sync_import'"));
    });

    test('i18n keys exist in both languages', () {
      for (final lang in ['zh', 'en']) {
        L.lang = lang;
        for (final k in [
          'sync_qr_btn',
          'sync_qr_title',
          'sync_qr_hint',
          'sync_qr_compact',
          'sync_qr_too_long',
          'sync_running',
          'sync_last_failed',
        ]) {
          expect(L.t(k), isNot(k), reason: '$lang/$k');
        }
      }
      L.lang = 'zh';
    });
  });

  testWidgets('QR view and too-long dialog render honestly', (tester) async {
    L.lang = 'zh';
    final payload = SyncBundle.qrPayload(_smallStore());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SyncQrView(image: payload.image!, side: 200)),
      ),
    );
    expect(find.byType(SyncQrView), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);

    final tooLong = SyncQrPayload(
      code: 'EAR1.${'a' * 4000}',
      fullCode: 'EAR1.${'a' * 4000}',
      image: null,
      compact: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showSyncQrDialog(context, tooLong),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('太长了'), findsOneWidget);
    expect(find.byType(SyncQrView), findsNothing);
  });
}
