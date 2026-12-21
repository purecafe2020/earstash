import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'pacer.dart';

/// Offline cache in a user-chosen folder (default: app documents
/// /earstash-cache). The index lives inside the folder, so moving
/// or copying the whole folder keeps the cache usable. Cached
/// tracks play locally with no network; the player prefers a
/// cached file over re-resolving a signed remote URL.
class CachedTrack {
  const CachedTrack({
    required this.track,
    required this.fileName,
    required this.bytes,
    required this.cachedAt,
  });
  final Track track;
  final String fileName;
  final int bytes;
  final DateTime cachedAt;

  Map<String, dynamic> toJson() => {
    'track': track.toJson(),
    'fileName': fileName,
    'bytes': bytes,
    'cachedAt': cachedAt.toIso8601String(),
  };

  factory CachedTrack.fromJson(Map<String, dynamic> j) => CachedTrack(
    track: Track.fromJson(Map<String, dynamic>.from(j['track'] as Map)),
    fileName: j['fileName'] as String,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    cachedAt:
        DateTime.tryParse(j['cachedAt'] as String? ?? '') ?? DateTime.now(),
  );
}

typedef CacheDownloader =
    Future<
      ({
        int statusCode,
        Stream<List<int>> body,
        String? contentType,
        int? contentLength,
      })
    >
    Function(Uri uri, Map<String, String> headers);

class OfflineCache {
  OfflineCache({
    this.folderPath,
    CacheDownloader? downloader,
    PacerFactory? pacerFactory,
  }) : _downloader = downloader ?? _httpDownload,
       _pacerFactory = pacerFactory ?? defaultPacer;

  /// Null/empty = default app-documents cache folder.
  final String? folderPath;
  final CacheDownloader _downloader;
  final PacerFactory _pacerFactory;

  static const indexFileName = 'earstash-cache-index.json';

  Future<Directory> directory() async {
    final custom = folderPath?.trim() ?? '';
    final dir = custom.isNotEmpty
        ? Directory(custom)
        : Directory(
            '${(await getApplicationDocumentsDirectory()).path}/earstash-cache',
          );
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _indexFile() async =>
      File('${(await directory()).path}/$indexFileName');

  Future<List<CachedTrack>> list() async {
    try {
      final dir = await directory();
      final file = File('${dir.path}/$indexFileName');
      if (!await file.exists()) return const [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const [];
      final out = <CachedTrack>[];
      for (final e in decoded) {
        try {
          final item = CachedTrack.fromJson(
            Map<String, dynamic>.from(e as Map),
          );
          // Index follows the folder; drop rows whose file is gone.
          if (await File('${dir.path}/${item.fileName}').exists()) {
            out.add(item);
          }
        } catch (_) {
          // Skip corrupt rows, keep the rest usable.
        }
      }
      out.sort((a, b) => b.cachedAt.compareTo(a.cachedAt));
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeIndex(List<CachedTrack> items) async {
    final file = await _indexFile();
    await file.writeAsString(jsonEncode(items.map((e) => e.toJson()).toList()));
  }

  static bool _sameTrack(Track a, Track b) =>
      a.id == b.id ||
      (a.sourceUrl != null &&
          a.sourceUrl!.isNotEmpty &&
          a.sourceUrl == b.sourceUrl) ||
      (a.uri.isNotEmpty && a.uri == b.uri);

  /// Local playable copy of [track] if cached, else null. Identity
  /// (id/title) is preserved so progress/queue stay coherent.
  Future<Track?> lookup(Track track) async {
    if (track.source == TrackSource.text) return null;
    try {
      final dir = await directory();
      for (final item in await list()) {
        if (!_sameTrack(item.track, track)) continue;
        final path = '${dir.path}/${item.fileName}';
        if (!await File(path).exists()) return null;
        return Track(
          id: track.id,
          title: track.title,
          subtitle: track.subtitle.isEmpty
              ? item.track.subtitle
              : track.subtitle,
          uri: path,
          artwork: track.artwork ?? item.track.artwork,
          source: TrackSource.local,
          durationSec: track.durationSec ?? item.track.durationSec,
          sourceUrl: track.sourceUrl ?? item.track.sourceUrl,
          published: track.published ?? item.track.published,
        );
      }
    } catch (_) {
      // Cache lookup must never block online playback.
    }
    return null;
  }

  static String extensionFor(String uri, String? contentType) {
    final path = Uri.tryParse(uri)?.path.toLowerCase() ?? '';
    final m = RegExp(r'\.(mp3|m4a|aac|flac|ogg|opus|wav|m4b)$')
        .firstMatch(path);
    if (m != null) return m.group(1)!;
    final type = (contentType ?? '').toLowerCase();
    if (type.contains('mp4') || type.contains('m4a')) return 'm4a';
    if (type.contains('aac')) return 'aac';
    if (type.contains('flac')) return 'flac';
    if (type.contains('ogg') || type.contains('opus')) return 'ogg';
    if (type.contains('wav')) return 'wav';
    return 'mp3';
  }

  static String fileNameFor(Track track, String extension) {
    final digest = sha256
        .convert(utf8.encode('${track.id}|${track.sourceUrl ?? track.uri}'))
        .toString()
        .substring(0, 16);
    final safeTitle = track.title
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final shortTitle = safeTitle.length > 48
        ? safeTitle.substring(0, 48)
        : safeTitle;
    return '${shortTitle.isEmpty ? 'earstash' : shortTitle}-$digest.$extension';
  }

  /// Download [track] into the cache folder. Only resolved remote
  /// audio can be cached; lazy links must be resolved by the
  /// caller first so signed URLs are fresh.
  ///
  /// The pull is always paced (see pacer.dart), never full
  /// speed: [background] cache-while-play runs at most at the
  /// playback rate so it cannot starve or outrun playback;
  /// an explicit user download may run faster but is still
  /// capped, strictly so on throttling-prone CDNs. When
  /// [shouldContinue] turns false (track switched away) the
  /// download aborts with [PacingAborted] and the partial file
  /// is deleted, instead of competing with the new track.
  Future<CachedTrack> cacheTrack(
    Track track, {
    bool background = false,
    double speed = 1.0,
    bool Function()? shouldContinue,
  }) async {
    final uri = Uri.tryParse(track.uri.trim());
    if (track.source == TrackSource.text ||
        uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw StateError('only resolved remote audio can be cached');
    }
    final existing = await lookup(track);
    if (existing != null) {
      final items = await list();
      return items.firstWhere((e) => _sameTrack(e.track, track));
    }
    final dir = await directory();
    final res = await _downloader(uri, track.headers);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('cache download HTTP ${res.statusCode}');
    }
    final fileName = fileNameFor(
      track,
      extensionFor(track.uri, res.contentType),
    );
    final part = File('${dir.path}/$fileName.part');
    final sink = part.openWrite();
    var bytes = 0;
    try {
      final pacer = background
          ? _pacerFactory(
              bytesPerSecond: cacheWhilePlayPaceBytesPerSecond(
                totalBytes: res.contentLength,
                durationSec: track.durationSec,
                speed: speed,
              ),
              burstBytes: cacheWhilePlayBurstBytes,
            )
          : _pacerFactory(
              bytesPerSecond: explicitCachePaceBytesPerSecond(
                totalBytes: res.contentLength,
                durationSec: track.durationSec,
                host: uri.host,
              ),
              burstBytes: explicitCacheBurstBytes,
            );
      await for (final chunk
          in paced(res.body, pacer, shouldContinue: shouldContinue)) {
        bytes += chunk.length;
        sink.add(chunk);
      }
      await sink.close();
    } catch (_) {
      await sink.close();
      if (await part.exists()) await part.delete();
      rethrow;
    }
    if (bytes == 0) {
      if (await part.exists()) await part.delete();
      throw StateError('cache download was empty');
    }
    final target = File('${dir.path}/$fileName');
    if (await target.exists()) await target.delete();
    await part.rename(target.path);
    final item = CachedTrack(
      track: track,
      fileName: fileName,
      bytes: bytes,
      cachedAt: DateTime.now(),
    );
    final items = [...await list()]
      ..removeWhere((e) => _sameTrack(e.track, track))
      ..insert(0, item);
    await _writeIndex(items);
    return item;
  }

  Future<void> remove(CachedTrack item) async {
    final dir = await directory();
    final file = File('${dir.path}/${item.fileName}');
    if (await file.exists()) await file.delete();
    final items = [...await list()]
      ..removeWhere((e) => e.fileName == item.fileName);
    await _writeIndex(items);
  }

  Future<({int count, int bytes, String path})> stats() async {
    final dir = await directory();
    final items = await list();
    return (
      count: items.length,
      bytes: items.fold<int>(0, (sum, e) => sum + e.bytes),
      path: dir.path,
    );
  }

  static Future<
    ({
      int statusCode,
      Stream<List<int>> body,
      String? contentType,
      int? contentLength,
    })
  >
  _httpDownload(Uri uri, Map<String, String> headers) async {
    final request = http.Request('GET', uri)..headers.addAll(headers);
    final response = await http.Client().send(request);
    return (
      statusCode: response.statusCode,
      body: response.stream,
      contentType: response.headers['content-type'],
      contentLength: response.contentLength,
    );
  }
}

String formatCacheBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
