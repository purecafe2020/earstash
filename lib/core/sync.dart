import 'dart:convert';
import 'dart:io';

import 'package:qr/qr.dart';

import 'aggregate.dart';
import 'hub.dart';
import 'models.dart';
import 'store.dart';

/// No-account sync MVP: a portable "sync code" (gzip+base64url JSON)
/// the user copies between phone and PC (chat/file/clipboard).
/// Contains subscriptions (metadata only, episodes re-fetched),
/// playlists, hub collections, progress, recent.
/// Deliberately excludes: credentials, local file paths, text books.
/// Import MERGES (union; progress newest-wins) so neither side
/// loses data. No server, no account: docs/sync-plan.md.
class SyncBundle {
  static const prefix = 'EAR1.';

  /// [compact] drops only re-fetchable/decorative data (feed
  /// artwork/description/author, track artwork, recent list) so
  /// the code can fit a scannable QR; subscriptions (feed URL +
  /// title), playlists, collections, progress and settings all
  /// stay, and import is the unchanged merge. Used only for the
  /// QR when the full code is too dense, and labelled as such.
  static Map<String, dynamic> exportJson(Store s,
          {bool compact = false}) =>
      {
        'v': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'subscriptions': [
          for (final sub in s.subscriptions)
            if (compact)
              {'feedUrl': sub.feedUrl, 'title': sub.title}
            else
              {
                'feedUrl': sub.feedUrl,
                'title': sub.title,
                'artwork': sub.artwork,
                'description': sub.description,
                'author': sub.author,
                'language': sub.language,
                'category': sub.category,
              }
        ],
        'playlists': [
          for (final pl in s.playlists)
            if (compact)
              {
                'id': pl.id,
                'name': pl.name,
                'tracks': [
                  for (final t in pl.tracks)
                    (t.toJson()..remove('artwork')),
                ],
              }
            else
              pl.toJson(),
        ],
        'collections': s.collections.map((e) => e.toJson()).toList(),
        'progress': s.progress.map((k, v) => MapEntry(k, v.toJson())),
        'recent': compact
            ? const []
            : s.recent.map((e) => e.toJson()).toList(),
        'themeMode': s.themeMode,
        'largeScreenMode': s.largeScreenMode,
        'language': s.language,
        'speed': s.speed,
        'bilingualSubtitles': s.bilingualSubtitles,
        'autoContinueFeatured': s.autoContinueFeatured,
        'regionMode': s.regionMode.name,
        'domesticSearchSource': s.domesticSearchSource.name,
        'overseasSearchSource': s.overseasSearchSource.name,
      };

  static String encode(Store s, {bool compact = false}) {
    final raw = utf8.encode(jsonEncode(exportJson(s, compact: compact)));
    return '$prefix${base64Url.encode(gzip.encode(raw))}';
  }

  /// Densest QR we will show: version 30 (137 modules). Denser
  /// codes fit more bytes but a phone camera cannot reliably
  /// read them off a screen, so beyond this we say so honestly
  /// and point at copy/paste instead of showing a dead QR.
  static const qrMaxTypeNumber = 30;

  /// QR image for [code], or null when it is too long/dense to
  /// scan. Offline, generated on-device (package:qr, pure Dart).
  static QrImage? qrImageFor(String code) {
    try {
      final qr = QrCode(
        payload: QrPayload.fromString(code),
        errorCorrectLevel: QrErrorCorrectLevel.medium,
      );
      if (qr.typeNumber > qrMaxTypeNumber) return null;
      return QrImage(qr);
    } on InputTooLongException {
      return null;
    }
  }

  /// Best QR payload for this store: full code first, compact
  /// code when the full one is unscannable, otherwise
  /// [SyncQrPayload.image] is null and the UI must fall back to
  /// copy/paste ([SyncQrPayload.fullCode] still feeds copy).
  static SyncQrPayload qrPayload(Store s) {
    final full = encode(s);
    final fullImage = qrImageFor(full);
    if (fullImage != null) {
      return SyncQrPayload(
          code: full, fullCode: full, image: fullImage, compact: false);
    }
    final compact = encode(s, compact: true);
    final compactImage = qrImageFor(compact);
    if (compactImage != null) {
      return SyncQrPayload(
          code: compact,
          fullCode: full,
          image: compactImage,
          compact: true);
    }
    return SyncQrPayload(
        code: full, fullCode: full, image: null, compact: false);
  }

  static Map<String, dynamic> decode(String code) {
    var c = code.trim();
    // Tolerate codes pasted with surrounding text/newlines.
    final i = c.indexOf(prefix);
    if (i < 0) throw const FormatException('不是 Earstash 同步码');
    c = RegExp(r'[A-Za-z0-9_\-=]+').firstMatch(c.substring(i + prefix.length))?.group(0) ?? '';
    final raw = gzip.decode(base64Url.decode(base64Url.normalize(c)));
    final j = jsonDecode(utf8.decode(raw));
    if (j is! Map || j['v'] != 1) {
      throw const FormatException('同步码版本不支持');
    }
    return Map<String, dynamic>.from(j);
  }

  /// Merge [j] into [s]; returns human summary counts.
  static Map<String, int> mergeInto(Store s, Map<String, dynamic> j) {
    var subs = 0, lists = 0, cols = 0, prog = 0;
    for (final e in (j['subscriptions'] as List?) ?? []) {
      final m = Map<String, dynamic>.from(e as Map);
      if (s.subscriptions.any((x) => x.feedUrl == m['feedUrl'])) continue;
      s.subscriptions.add(Subscription(
        feedUrl: m['feedUrl'] as String,
        title: (m['title'] as String?) ?? m['feedUrl'] as String,
        artwork: m['artwork'] as String?,
        description: m['description'] as String?,
        author: m['author'] as String?,
        language: m['language'] as String?,
        category: m['category'] as String?,
      ));
      subs++;
    }
    for (final e in (j['playlists'] as List?) ?? []) {
      final p = Playlist.fromJson(Map<String, dynamic>.from(e as Map));
      final mine = s.playlists.where((x) => x.id == p.id).firstOrNull;
      if (mine == null) {
        s.playlists.add(p);
        lists++;
      } else {
        // Playlist default tracks is const []: reassign a
        // growable copy instead of .add (which would throw).
        final have = mine.tracks.map((x) => x.id).toSet();
        mine.tracks = [
          ...mine.tracks,
          for (final t in p.tracks)
            if (have.add(t.id)) t,
        ];
      }
    }
    for (final e in (j['collections'] as List?) ?? []) {
      final c = CollectionItem.fromJson(Map<String, dynamic>.from(e as Map));
      if (s.collections.any((x) => x.url == c.url)) continue;
      s.collections.add(c);
      cols++;
    }
    ((j['progress'] as Map?) ?? {}).forEach((k, v) {
      final p = Progress.fromJson(Map<String, dynamic>.from(v as Map));
      final mine = s.progress[k.toString()];
      if (mine == null || p.updated.isAfter(mine.updated)) {
        s.progress[k.toString()] = p;
        prog++;
      }
    });
    for (final e in (j['recent'] as List?) ?? []) {
      final t = Track.fromJson(Map<String, dynamic>.from(e as Map));
      if (!s.recent.any((x) => x.id == t.id)) s.recent.add(t);
    }
    if (s.recent.length > 30) s.recent = s.recent.sublist(0, 30);
    // Plain settings (older codes lack them; only apply present
    // keys so a v1 code from an old build never resets these).
    if (j['themeMode'] is String) s.themeMode = j['themeMode'] as String;
    if (j['largeScreenMode'] is String) {
      s.largeScreenMode = j['largeScreenMode'] as String;
    }
    if (j['language'] is String) s.language = j['language'] as String;
    if (j['speed'] is num) s.speed = (j['speed'] as num).toDouble();
    if (j['bilingualSubtitles'] is bool) {
      s.bilingualSubtitles = j['bilingualSubtitles'] as bool;
    }
    if (j['autoContinueFeatured'] is bool) {
      s.autoContinueFeatured = j['autoContinueFeatured'] as bool;
    }
    if (j['regionMode'] is String) {
      s.regionMode = regionModeFrom(
        j['regionMode'] as String,
        zh: s.language == 'zh',
      );
    }
    s.domesticSearchSource = searchSourceFrom(
      j['domesticSearchSource'] as String?,
      RegionMode.domestic,
    );
    s.overseasSearchSource = searchSourceFrom(
      j['overseasSearchSource'] as String?,
      RegionMode.overseas,
    );
    // Older codes may carry removed keys (interests etc.):
    // unknown keys are ignored, never applied.
    return {'subscriptions': subs, 'playlists': lists, 'collections': cols, 'progress': prog};
  }
}

/// Result of [SyncBundle.qrPayload]: the code to show/copy, its
/// QR image (null = too long to scan, use copy/paste), and
/// whether [code] is the labelled compact variant.
class SyncQrPayload {
  const SyncQrPayload({
    required this.code,
    required this.fullCode,
    required this.image,
    required this.compact,
  });

  /// Code encoded in the QR (compact variant when [compact]).
  final String code;

  /// Full code, always what the copy button copies.
  final String fullCode;
  final QrImage? image;
  final bool compact;
}
