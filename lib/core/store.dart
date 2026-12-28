import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';

import 'aggregate.dart';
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
  String largeScreenMode = 'auto'; // auto|on|off (TV/car)
  String language = 'zh';
  double speed = 1.0;
  bool bilingualSubtitles = true;
  int lastUpdateCheckMs = 0;
  // Removed settings (BYO-key AI config, declared interests,
  // YouTube login flag) are simply not read on load, so their
  // orphan keys in an old store file are dropped on next save.
  // Subscriptions / playlists / collections / books are never
  // touched by that cleanup.
  bool autoContinueFeatured = true; // queue end -> 精选 continue
  // Own-account Bilibili / Xiaoyuzhou login flags: the session
  // stays in the device WebView, only a local flag is stored.
  // Gates account sync in Settings. (YouTube login was removed:
  // Google blocks embedded-WebView sign-in; its old login-flag
  // key in a previous store file is ignored and dropped on save.)
  bool biliLoginDone = false;
  bool xyzLoginDone = false;

  void setBiliLoginDone(bool v) {
    biliLoginDone = v;
    save();
  }

  void setXyzLoginDone(bool v) {
    xyzLoginDone = v;
    save();
  }

  // Last account-sync outcome per platform ('bilibili'/
  // 'xiaoyuzhou'): summary text + epoch ms, shown on the one-row
  // sync cards in Settings so state survives restarts.
  Map<String, String> lastSyncSummary = {};
  Map<String, int> lastSyncMs = {};
  // Last failure per platform (short error + epoch ms), so a
  // failed sync stays visible on the card after the snackbar
  // is gone instead of the card still showing the old success.
  Map<String, String> lastSyncError = {};
  Map<String, int> lastSyncErrorMs = {};

  void recordSync(String platform, String summary) {
    lastSyncSummary[platform] = summary;
    lastSyncMs[platform] = DateTime.now().millisecondsSinceEpoch;
    lastSyncError.remove(platform);
    lastSyncErrorMs.remove(platform);
    save();
  }

  void recordSyncFailure(String platform, Object error) {
    var text = '$error'.trim();
    if (text.length > 120) text = '${text.substring(0, 120)}…';
    lastSyncError[platform] = text;
    lastSyncErrorMs[platform] = DateTime.now().millisecondsSinceEpoch;
    save();
  }

  void clearSyncFailure(String platform) {
    final hadError = lastSyncError.remove(platform) != null;
    final hadMs = lastSyncErrorMs.remove(platform) != null;
    if (hadError || hadMs) save();
  }
  // Recent aggregate-search keywords under one key ('all'),
  // newest first. Legacy bili|yt|want lists are merged on load.
  Map<String, List<String>> searchHistory = {};
  // Manual domestic/overseas logic switch (source priority).
  // Default follows UI language once; user choice persists and
  // is never inferred from IP (travel/proxy would misclassify).
  RegionMode regionMode = RegionMode.domestic;
  // Search-box source dropdown, remembered per region (domestic
  // B站 vs overseas YouTube must not overwrite each other).
  SearchSource domesticSearchSource = SearchSource.aggregate;
  SearchSource overseasSearchSource = SearchSource.aggregate;

  SearchSource searchSourceFor(RegionMode mode) {
    final source = mode == RegionMode.domestic
        ? domesticSearchSource
        : overseasSearchSource;
    // A source removed from the dropdown (e.g. 番茄畅听, not
    // directly searchable) falls back to aggregate instead of
    // leaving the dropdown with an unlisted value.
    return searchSourceOptions(mode).contains(source)
        ? source
        : SearchSource.aggregate;
  }

  void setSearchSource(RegionMode mode, SearchSource source) {
    final value = searchSourceOptions(mode).contains(source)
        ? source
        : SearchSource.aggregate;
    if (mode == RegionMode.domestic) {
      domesticSearchSource = value;
    } else {
      overseasSearchSource = value;
    }
  }

  // User-chosen offline cache folder; null = app documents
  // /earstash-cache. Device-local path, excluded from sync.
  String? cacheDir;
  // Cached subtitle lines (incl. translations) per track id, newest last.
  Map<String, List<SubtitleLine>> subtitleCache = {};

  File? _file;
  bool _loaded = false;
  bool _notifyQueued = false;

  /// Notify listeners, deferring to after the frame when called
  /// during build/layout/paint (persistentCallbacks). Several
  /// startup paths (store load, update check, sub-update check)
  /// can land a save() while a Builder ancestor is building;
  /// notifying then throws setState-during-build on the root
  /// AnimatedBuilder and the frame (e.g. large-screen toggle)
  /// never paints. Coalesced: one deferred notify per frame.
  void notifySafely() {
    SchedulerBinding? binding;
    try {
      binding = SchedulerBinding.instance;
    } on FlutterError {
      binding = null; // plain unit tests: no frame, notify now
    }
    if (binding != null &&
        binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      if (_notifyQueued) return;
      _notifyQueued = true;
      binding.addPostFrameCallback((_) {
        _notifyQueued = false;
        notifyListeners();
      });
      return;
    }
    notifyListeners();
  }
  Timer? _saveTimer;
  bool _writing = false;
  bool _dirty = false;
  final List<Completer<void>> _saveWaiters = [];

  Future<void> load() async {
    if (_loaded) return;
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/earstash.json');
    // Main file first, then the last-known-good .bak: a kill or
    // power loss mid-write must not zero the library (the old
    // direct writeAsString truncated the only copy, and the
    // catch below then started clean and overwrote it).
    for (final candidate in [_file!, File('${_file!.path}.bak')]) {
      if (!await candidate.exists()) continue;
      try {
        final j =
            jsonDecode(await candidate.readAsString()) as Map<String, dynamic>;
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
        largeScreenMode = (j['largeScreenMode'] as String?) ?? 'auto';
        language = (j['language'] as String?) ?? 'zh';
        speed = (j['speed'] as num?)?.toDouble() ?? 1.0;
        bilingualSubtitles = (j['bilingualSubtitles'] as bool?) ?? true;
        lastUpdateCheckMs = (j['lastUpdateCheckMs'] as num?)?.toInt() ?? 0;
        autoContinueFeatured = (j['autoContinueFeatured'] as bool?) ?? true;
        biliLoginDone = (j['biliLoginDone'] as bool?) ?? false;
        xyzLoginDone = (j['xyzLoginDone'] as bool?) ?? false;
        if (j['lastSyncSummary'] is Map) {
          lastSyncSummary = (j['lastSyncSummary'] as Map)
              .map((k, v) => MapEntry(k.toString(), v.toString()));
        }
        if (j['lastSyncMs'] is Map) {
          lastSyncMs = (j['lastSyncMs'] as Map).map(
              (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
        }
        // YouTube account sync was removed; drop its orphan
        // last-sync record from older store files.
        if (j['lastSyncError'] is Map) {
          lastSyncError = (j['lastSyncError'] as Map)
              .map((k, v) => MapEntry(k.toString(), v.toString()));
        }
        if (j['lastSyncErrorMs'] is Map) {
          lastSyncErrorMs = (j['lastSyncErrorMs'] as Map).map(
              (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
        }
        lastSyncSummary.remove('youtube');
        lastSyncMs.remove('youtube');
        lastSyncError.remove('youtube');
        lastSyncErrorMs.remove('youtube');
        searchHistory = ((j['searchHistory'] as Map?) ?? {}).map(
          (k, v) => MapEntry(
            k.toString(),
            ((v as List?) ?? []).map((e) => '$e').toList(),
          ),
        );
        // One aggregate box = one history. Merge legacy per-tab
        // lists (want first, then bili/yt) deduped, capped.
        if (!searchHistory.containsKey('all')) {
          final merged = <String>[];
          for (final tab in ['want', 'bili', 'yt']) {
            for (final q in searchHistory[tab] ?? const <String>[]) {
              if (!merged.any((e) => e.toLowerCase() == q.toLowerCase())) {
                merged.add(q);
              }
            }
          }
          if (merged.isNotEmpty) {
            searchHistory = {'all': merged.take(searchHistoryCap).toList()};
          }
        }
        regionMode = regionModeFrom(
          j['regionMode'] as String?,
          zh: language == 'zh',
        );
        cacheDir = j['cacheDir'] as String?;
        domesticSearchSource = searchSourceFrom(
          j['domesticSearchSource'] as String?,
          RegionMode.domestic,
        );
        overseasSearchSource = searchSourceFrom(
          j['overseasSearchSource'] as String?,
          RegionMode.overseas,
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
        break; // parsed OK; do not consult the backup
      } catch (_) {
        // Corrupt candidate: try the backup; if both fail,
        // start clean rather than crash.
      }
    }
    _loaded = true;
    notifySafely();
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
    notifySafely();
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
      // Atomic-ish replace: write tmp fully (flushed), keep the
      // previous good file as .bak, then rename over. A crash
      // anywhere leaves either the old or the new complete
      // file, never a truncated only copy.
      final tmp = File('${_file!.path}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      try {
        if (await _file!.exists()) {
          await _file!.copy('${_file!.path}.bak');
        }
      } catch (_) {}
      try {
        await tmp.rename(_file!.path);
      } on FileSystemException {
        // Windows rename cannot overwrite an existing file.
        if (await _file!.exists()) await _file!.delete();
        await tmp.rename(_file!.path);
      }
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
      'largeScreenMode': largeScreenMode,
      'language': language,
      'speed': speed,
      'bilingualSubtitles': bilingualSubtitles,
      'lastUpdateCheckMs': lastUpdateCheckMs,
      'autoContinueFeatured': autoContinueFeatured,
      'biliLoginDone': biliLoginDone,
      'xyzLoginDone': xyzLoginDone,
      'lastSyncSummary': lastSyncSummary,
      'lastSyncMs': lastSyncMs,
      'lastSyncError': lastSyncError,
      'lastSyncErrorMs': lastSyncErrorMs,
      'searchHistory': searchHistory,
      'regionMode': regionMode.name,
      'domesticSearchSource': domesticSearchSource.name,
      'overseasSearchSource': overseasSearchSource.name,
      'cacheDir': cacheDir,
      'subtitleCache': subtitleCache.map(
        (k, v) => MapEntry(k, v.map((e) => e.toJson()).toList()),
      ),
    };
    return j;
  }

  static const searchHistoryCap = 12;

  /// Record an aggregate-search keyword: newest first, deduped
  /// case-insensitively, capped. Links are not keywords. The
  /// [tab] argument is kept for call-site compatibility; every
  /// keyword lands in the single 'all' history.
  void addSearchHistory(String tab, String keyword) {
    tab = 'all';
    final q = keyword.trim();
    if (q.isEmpty || q.contains('://') || q.length > 60) return;
    final list = searchHistory[tab] ??= [];
    list.removeWhere((e) => e.toLowerCase() == q.toLowerCase());
    list.insert(0, q);
    if (list.length > searchHistoryCap) {
      searchHistory[tab] = list.sublist(0, searchHistoryCap);
    }
  }

  void clearSearchHistory(String tab) => searchHistory.remove('all');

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
