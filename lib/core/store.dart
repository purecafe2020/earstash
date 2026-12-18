import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'ai.dart';
import 'hub.dart';
import 'models.dart';
import 'subtitles.dart';

/// Single JSON document store in app documents dir. Deliberately simple
/// for MVP; swap for sqlite when library grows.
class Store extends ChangeNotifier {
  List<Subscription> subscriptions = [];
  List<Playlist> playlists = [];
  List<Track> localTracks = [];
  List<TextBook> books = [];
  Map<String, Progress> progress = {};
  List<Track> recent = []; // continue-listening, most recent first
  List<CollectionItem> collections = []; // aggregation hub收藏
  String themeMode = 'system'; // system|light|dark
  String language = 'zh';
  double speed = 1.0;
  AiConfig ai = AiConfig();
  bool bilingualSubtitles = true;
  int lastUpdateCheckMs = 0;
  // Legacy declared preferences: kept only so old store/sync data
  // round-trips. Home now derives taste from actual listening
  // (最近在听); nothing reads these for UI or picks any more.
  List<String> interests = [];
  bool interestsChosen = false;
  bool autoContinueFeatured = true; // queue end -> 精选 continue
  // Recent search keywords per home tab: bili|yt|want, newest first.
  Map<String, List<String>> searchHistory = {};
  // Cached subtitle lines (incl. translations) per track id, newest last.
  Map<String, List<SubtitleLine>> subtitleCache = {};

  File? _file;
  bool _loaded = false;
  Timer? _saveTimer;
  bool _writing = false;
  bool _dirty = false;
  final List<Completer<void>> _saveWaiters = [];

  Future<void> load() async {
    if (_loaded) return;
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/earstash.json');
    if (await _file!.exists()) {
      try {
        final j =
            jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        subscriptions = ((j['subscriptions'] as List?) ?? [])
            .map(
              (e) => Subscription.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        playlists = ((j['playlists'] as List?) ?? [])
            .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        localTracks = ((j['localTracks'] as List?) ?? [])
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        books = ((j['books'] as List?) ?? [])
            .map((e) => TextBook.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        progress = ((j['progress'] as Map?) ?? {}).map(
          (k, v) => MapEntry(
            k.toString(),
            Progress.fromJson(Map<String, dynamic>.from(v as Map)),
          ),
        );
        recent = ((j['recent'] as List?) ?? [])
            .map((e) => Track.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        collections = ((j['collections'] as List?) ?? [])
            .map(
              (e) =>
                  CollectionItem.fromJson(Map<String, dynamic>.from(e as Map)),
            )
            .toList();
        themeMode = (j['themeMode'] as String?) ?? 'system';
        language = (j['language'] as String?) ?? 'zh';
        speed = (j['speed'] as num?)?.toDouble() ?? 1.0;
        if (j['ai'] is Map) {
          ai = AiConfig.fromJson(Map<String, dynamic>.from(j['ai'] as Map));
        }
        bilingualSubtitles = (j['bilingualSubtitles'] as bool?) ?? true;
        lastUpdateCheckMs = (j['lastUpdateCheckMs'] as num?)?.toInt() ?? 0;
        interests = ((j['interests'] as List?) ?? [])
            .map((e) => '$e')
            .toList();
        interestsChosen = (j['interestsChosen'] as bool?) ?? false;
        autoContinueFeatured = (j['autoContinueFeatured'] as bool?) ?? true;
        searchHistory = ((j['searchHistory'] as Map?) ?? {}).map(
          (k, v) => MapEntry(
            k.toString(),
            ((v as List?) ?? []).map((e) => '$e').toList(),
          ),
        );
        subtitleCache = ((j['subtitleCache'] as Map?) ?? {}).map(
          (k, v) => MapEntry(
            k.toString(),
            ((v as List?) ?? [])
                .map(
                  (e) => SubtitleLine.fromJson(
                    Map<String, dynamic>.from(e as Map),
                  ),
                )
                .toList(),
          ),
        );
      } catch (_) {
        // Corrupt store: start clean rather than crash.
      }
    }
    _loaded = true;
    notifyListeners();
  }

  /// Notify FIRST, persist in the background. The old save() encoded
  /// the whole library (every subscription's episodes, books,
  /// subtitle cache) synchronously and only notified after the disk
  /// write finished — tapping EN/中文 looked like a crash for seconds
  /// because no frame could paint until encode+write completed.
  /// Now: listeners rebuild on the next frame; writes are debounced
  /// and coalesced, JSON encoding runs in an isolate. The returned
  /// future still completes only once the data is on disk.
  Future<void> save() {
    notifyListeners();
    if (_file == null) return Future.value();
    _dirty = true;
    final waiter = Completer<void>();
    _saveWaiters.add(waiter);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 150), _flushSave);
    return waiter.future;
  }

  Future<void> _flushSave() async {
    if (_writing) {
      // A save landed mid-write and its debounce timer fired
      // here: re-arm instead of dropping it (search history
      // recorded during a write was lost this way).
      _saveTimer?.cancel();
      _saveTimer = Timer(const Duration(milliseconds: 150), _flushSave);
      return;
    }
    if (!_dirty) return;
    _writing = true;
    _dirty = false;
    final waiters = List.of(_saveWaiters);
    _saveWaiters.clear();
    try {
      final encoded = await compute(_encodeSnapshot, _snapshot());
      await _file!.writeAsString(encoded);
    } catch (_) {
      // Persistence failure must not crash the UI; next save retries.
    }
    _writing = false;
    for (final w in waiters) {
      if (!w.isCompleted) w.complete();
    }
    if (_dirty) unawaited(_flushSave());
  }

  Map<String, dynamic> _snapshot() {
    final j = {
      'subscriptions': subscriptions.map((e) => e.toJson()).toList(),
      'playlists': playlists.map((e) => e.toJson()).toList(),
      'localTracks': localTracks.map((e) => e.toJson()).toList(),
      'books': books.map((e) => e.toJson()).toList(),
      'progress': progress.map((k, v) => MapEntry(k, v.toJson())),
      'recent': recent.map((e) => e.toJson()).toList(),
      'collections': collections.map((e) => e.toJson()).toList(),
      'themeMode': themeMode,
      'language': language,
      'speed': speed,
      'ai': ai.toJson(),
      'bilingualSubtitles': bilingualSubtitles,
      'lastUpdateCheckMs': lastUpdateCheckMs,
      'interests': interests,
      'interestsChosen': interestsChosen,
      'autoContinueFeatured': autoContinueFeatured,
      'searchHistory': searchHistory,
      'subtitleCache': subtitleCache.map(
        (k, v) => MapEntry(k, v.map((e) => e.toJson()).toList()),
      ),
    };
    return j;
  }

  static const searchHistoryCap = 12;

  /// Record a keyword under its tab (bili|yt|want): newest first,
  /// deduped case-insensitively, capped. Links are not keywords.
  void addSearchHistory(String tab, String keyword) {
    final q = keyword.trim();
    if (q.isEmpty || q.contains('://') || q.length > 60) return;
    final list = searchHistory[tab] ??= [];
    list.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    list.insert(0, q);
    if (list.length > searchHistoryCap) {
      searchHistory[tab] = list.sublist(0, searchHistoryCap);
    }
  }

  void clearSearchHistory(String tab) => searchHistory.remove(tab);

  void touchRecent(Track t) {
    recent.removeWhere((e) => e.id == t.id);
    recent.insert(0, t);
    if (recent.length > 30) recent = recent.sublist(0, 30);
  }

  void cacheSubtitles(String trackId, List<SubtitleLine> lines) {
    subtitleCache.remove(trackId);
    subtitleCache[trackId] = lines;
    // Keep the store file sane: last 20 episodes' subtitles.
    while (subtitleCache.length > 20) {
      subtitleCache.remove(subtitleCache.keys.first);
    }
  }

  void setProgress(String trackId, int sec, int? dur) {
    progress[trackId] = Progress(
      trackId: trackId,
      positionSec: sec,
      durationSec: dur,
      updated: DateTime.now(),
    );
  }
}

/// Runs in an isolate via compute(): encoding a large library must
/// never block the UI thread.
String _encodeSnapshot(Map<String, dynamic> j) => jsonEncode(j);
