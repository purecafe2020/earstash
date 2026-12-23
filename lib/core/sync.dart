import 'dart:convert';
import 'dart:io';

import 'aggregate.dart';
import 'hub.dart';
import 'models.dart';
import 'store.dart';

/// No-account sync MVP: a portable "sync code" (gzip+base64url JSON)
/// the user copies between phone and PC (chat/file/clipboard).
/// Contains subscriptions (metadata only, episodes re-fetched),
/// playlists, hub collections, progress, recent, interests.
/// Deliberately excludes: AI API key, local file paths, text books.
/// Import MERGES (union; progress newest-wins) so neither side
/// loses data. Optional cloud design: docs/sync-plan.md.
class SyncBundle {
  static const prefix = 'EAR1.';

  static Map<String, dynamic> exportJson(Store s) => {
        'v': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'subscriptions': [
          for (final sub in s.subscriptions)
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
        'playlists': s.playlists.map((e) => e.toJson()).toList(),
        'collections': s.collections.map((e) => e.toJson()).toList(),
        'progress': s.progress.map((k, v) => MapEntry(k, v.toJson())),
        'recent': s.recent.map((e) => e.toJson()).toList(),
        'interests': s.interests,
        'interestsChosen': s.interestsChosen,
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

  static String encode(Store s) {
    final raw = utf8.encode(jsonEncode(exportJson(s)));
    return '$prefix${base64Url.encode(gzip.encode(raw))}';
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
    if (!s.interestsChosen && j['interestsChosen'] == true) {
      s.interests = ((j['interests'] as List?) ?? []).map((e) => '$e').toList();
      s.interestsChosen = true;
    }
    return {'subscriptions': subs, 'playlists': lists, 'collections': cols, 'progress': prog};
  }
}
