import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import 'dart:io' show Platform;

import 'dialogue.dart';
import 'header_proxy.dart';
import 'link_resolver.dart';
import 'i18n.dart';
import 'models.dart';
import 'offline_cache.dart';
import 'often_listened.dart';
import 'presets.dart';
import 'rss.dart';
import 'store.dart';

/// Screen-off playback: just_audio (lean, audio-only; no video libs)
/// behind audio_service for notification/lock-screen controls.
class EarHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer player = AudioPlayer();
  EarHandler() {
    player.playbackEventStream.listen(_broadcast);
    player.durationStream.listen((d) {
      final item = mediaItem.value;
      if (item != null && d != null) {
        mediaItem.add(item.copyWith(duration: d));
      }
    });
  }

  void _broadcast(PlaybackEvent event) {
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[player.processingState]!,
        playing: player.playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() => player.seekToNext();
  @override
  Future<void> skipToPrevious() => player.seekToPrevious();
  @override
  Future<void> setSpeed(double speed) => player.setSpeed(speed);
}

/// Friendly playback failure: message is user-facing (host + reason),
/// never a raw SocketException / PlayerException dump.
class PlaybackException implements Exception {
  PlaybackException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AudioProbeResult {
  const AudioProbeResult({
    required this.ok,
    this.statusCode,
    this.reason, // forbidden|not_found|timeout|network|http
    this.finalUri,
  });
  final bool ok;
  final int? statusCode;
  final String? reason;

  /// Final URL after redirects. Hand THIS to the player: some
  /// Windows player backends fail on redirector enclosures
  /// (e.g. Ximalaya jt.ximalaya.com -> podcast.xmcdn.com m4a)
  /// even though the probe followed the redirect fine.
  final Uri? finalUri;
}

typedef AudioProbeFn = Future<AudioProbeResult> Function(
  Uri uri,
  Map<String, String> headers,
);

/// Pre-flight check for remote audio. Many podcast CDNs reject the
/// player's default UA or serve expired signed links; probing a 1KB
/// Range first lets us send proper headers, upgrade http->https, and
/// explain 403/404/timeout instead of hanging in setAudioSource.
class PlaybackProbe {
  static const probeTimeout = Duration(seconds: 8);
  static const loadTimeout = Duration(seconds: 20);
  static const userAgent = 'Earstash/0.4 (podcast client)';

  /// Headers for both probe and just_audio: our UA/Accept by default,
  /// track headers (Referer, signed-link UA, ...) win case-insensitively.
  static Map<String, String> headersFor(Map<String, String> trackHeaders) {
    final out = <String, String>{
      'User-Agent': userAgent,
      'Accept': 'audio/*, */*;q=0.8',
    };
    for (final e in trackHeaders.entries) {
      out.removeWhere((k, _) => k.toLowerCase() == e.key.toLowerCase());
      out[e.key] = e.value;
    }
    return out;
  }

  /// Ximalaya RSS enclosures wrap the real CDN URL in ?jt=.
  /// Unwrap as a player fallback candidate (public RSS data).
  static Uri? unwrapJt(Uri uri) {
    final jt = uri.queryParameters['jt'];
    if (jt == null || jt.isEmpty) return null;
    final u = Uri.tryParse(jt);
    return (u != null && (u.scheme == 'http' || u.scheme == 'https'))
        ? u
        : null;
  }

  static Uri httpsUpgrade(Uri uri) =>
      uri.replace(scheme: 'https', port: uri.port == 80 ? 443 : uri.port);

  /// Probe [uri]; on http failure retry the https upgrade once.
  /// Returns the URI + headers to hand to just_audio, or throws
  /// [PlaybackException] with a friendly host+reason message.
  static Future<({Uri uri, Map<String, String> headers})> resolve(
    Uri uri,
    Map<String, String> trackHeaders, {
    AudioProbeFn? probe,
  }) async {
    final headers = headersFor(trackHeaders);
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return (uri: uri, headers: headers);
    }
    final fn = probe ?? probeUrl;
    final first = await fn(uri, headers);
    if (first.ok) return (uri: first.finalUri ?? uri, headers: headers);
    if (uri.scheme == 'http') {
      final upgraded = httpsUpgrade(uri);
      final second = await fn(upgraded, headers);
      if (second.ok) {
        return (uri: second.finalUri ?? upgraded, headers: headers);
      }
      // Prefer the https verdict when the server actually answered;
      // a bare network failure there says less than e.g. http 403.
      final verdict = second.statusCode != null ? second : first;
      throw PlaybackException(friendly(verdict, upgraded));
    }
    throw PlaybackException(friendly(first, uri));
  }

  /// GET with Range: bytes=0-1023, reading at most ~1KB (servers that
  /// ignore Range must not make us download the whole episode).
  static Future<AudioProbeResult> probeUrl(
    Uri uri,
    Map<String, String> headers,
  ) async {
    final client = http.Client();
    final sw = Stopwatch()..start();
    Duration remaining() {
      final left = probeTimeout - sw.elapsed;
      return left > const Duration(milliseconds: 200)
          ? left
          : const Duration(milliseconds: 200);
    }

    try {
      var current = uri;
      var hdrs = {...headers, 'Range': 'bytes=0-1023'};
      for (var hop = 0; hop <= 5; hop++) {
        final req = http.Request('GET', current)
          ..followRedirects = false
          ..headers.addAll(hdrs);
        final res = await client.send(req).timeout(remaining());
        final code = res.statusCode;
        if (code >= 300 && code < 400) {
          final loc = res.headers['location'];
          await res.stream
              .drain<void>()
              .timeout(remaining())
              .catchError((_) {});
          if (loc == null || loc.isEmpty || hop == 5) {
            return AudioProbeResult(
              ok: false,
              statusCode: code,
              reason: 'http',
            );
          }
          final next = current.resolve(loc);
          if (next.host != current.host) {
            // Cross-host: drop credentials/referer, keep UA/Accept/Range.
            hdrs = {
              for (final e in hdrs.entries)
                if (!{
                  'authorization',
                  'cookie',
                  'referer',
                }.contains(e.key.toLowerCase()))
                  e.key: e.value,
            };
          }
          current = next;
          continue;
        }
        if (code == 401 || code == 403) {
          return AudioProbeResult(
            ok: false,
            statusCode: code,
            reason: 'forbidden',
          );
        }
        if (code == 404 || code == 410) {
          return AudioProbeResult(
            ok: false,
            statusCode: code,
            reason: 'not_found',
          );
        }
        if (code == 405 || code == 416 || code == 501) {
          return AudioProbeResult(
            ok: true,
            statusCode: code,
            finalUri: current,
          );
        }
        if (code != 200 && code != 206) {
          return AudioProbeResult(ok: false, statusCode: code, reason: 'http');
        }
        final ct = (res.headers['content-type'] ?? '').toLowerCase();
        if (ct.contains('text/html')) {
          return AudioProbeResult(
            ok: false,
            statusCode: code,
            reason: 'forbidden',
          );
        }
        var read = 0;
        await for (final chunk in res.stream.timeout(remaining())) {
          read += chunk.length;
          if (read >= 1024) break;
        }
        return AudioProbeResult(ok: true, statusCode: code, finalUri: current);
      }
      return const AudioProbeResult(ok: false, reason: 'http');
    } on TimeoutException {
      return const AudioProbeResult(ok: false, reason: 'timeout');
    } catch (_) {
      return const AudioProbeResult(ok: false, reason: 'network');
    } finally {
      client.close();
    }
  }

  static String friendly(AudioProbeResult r, Uri uri) {
    final host = uri.host.isEmpty ? uri.toString() : uri.host;
    final key = switch (r.reason) {
      'forbidden' => 'play_err_forbidden',
      'not_found' => 'play_err_not_found',
      'timeout' => 'play_err_timeout',
      'network' => 'play_err_network',
      _ => 'play_err_http',
    };
    return L
        .t(key)
        .replaceAll('{host}', host)
        .replaceAll('{code}', '${r.statusCode ?? ''}');
  }

  /// Map any playback error to a friendly message; raw exception
  /// text (which leaks stack-ish platform strings) never surfaces.
  static String friendlyError(Object e, {Uri? uri, bool loadTimeout = false}) {
    if (e is PlaybackException) return e.message;
    final host = (uri == null || uri.host.isEmpty) ? '' : uri.host;
    String fill(String key) => L.t(key).replaceAll('{host}', host);
    if (e is TimeoutException) {
      return host.isEmpty
          ? L.t('play_err_generic')
          : fill(loadTimeout ? 'play_err_load_timeout' : 'play_err_timeout');
    }
    final text = '$e';
    final code = RegExp(r'\b(401|403|404|410|429|5\d\d)\b')
        .firstMatch(text)
        ?.group(1);
    if (host.isNotEmpty && code != null) {
      final c = int.parse(code);
      return friendly(
        AudioProbeResult(
          ok: false,
          statusCode: c,
          reason: (c == 401 || c == 403)
              ? 'forbidden'
              : (c == 404 || c == 410)
              ? 'not_found'
              : 'http',
        ),
        uri!,
      );
    }
    if (host.isNotEmpty &&
        RegExp(
          r'socket|network|connection|host lookup|timed out',
          caseSensitive: false,
        ).hasMatch(text)) {
      return fill(
        text.toLowerCase().contains('timed out')
            ? 'play_err_timeout'
            : 'play_err_network',
      );
    }
    return L.t('play_err_generic');
  }
}

/// Mid-playback interruption watchdog (pure, testable): frequent
/// network drops used to leave the player buffering forever or
/// silently stopped, with no error and no resume. Reconnect when
/// playing but position has not advanced for [stallLimit], unless
/// paused / near the end / already reconnecting.
bool shouldReconnect({
  required bool playing,
  required bool buffering,
  required Duration position,
  required Duration? lastPosition,
  required DateTime now,
  required DateTime? lastAdvanceAt,
  Duration? duration,
  bool reconnecting = false,
  Duration stallLimit = const Duration(seconds: 15),
}) {
  if (!playing || reconnecting || lastAdvanceAt == null) return false;
  if (duration != null &&
      duration > Duration.zero &&
      position >= duration - const Duration(seconds: 3)) {
    return false;
  }
  return now.difference(lastAdvanceAt) >= stallLimit;
}

/// Backoff for reconnect attempts: 1/2/4/8/15s, then give up
/// honestly (null) instead of looping forever.
Duration? reconnectDelay(int attempt) => switch (attempt) {
      0 => const Duration(seconds: 1),
      1 => const Duration(seconds: 2),
      2 => const Duration(seconds: 4),
      3 => const Duration(seconds: 8),
      4 => const Duration(seconds: 15),
      _ => null,
    };

class PlayerController extends ChangeNotifier {
  final Store store;
  EarHandler? handler;
  List<Track> queue = [];
  int index = -1;
  // Dynamic queue window: the FULL source list is retained, only a
  // page is materialized in [queue]. Crossing the page edge (next /
  // previous / auto-next / queue-sheet jump) slides the window, so
  // episode 101+ of a 3066-episode feed plays like any other.
  List<Track> _sourceTracks = [];
  int queueTotal = 0;
  int queueOffset = 0;
  static const queueCap = 100;
  bool get queueCapped => queueTotal > queue.length;
  List<Track> get queueTracks =>
      _sourceTracks.isNotEmpty ? _sourceTracks : queue;
  int get globalIndex => queueOffset + index;
  bool get hasNext => globalIndex + 1 < queueTracks.length;
  bool get hasPrevious => globalIndex > 0;

  /// Window [offset, offset+cap) around [start]: a little history,
  /// mostly what's next; clamped at both ends.
  static ({int offset, int index}) queueWindow(int total, int start,
      {int cap = queueCap}) {
    if (total <= cap) return (offset: 0, index: start);
    var begin = start - 10;
    if (begin < 0) begin = 0;
    if (begin + cap > total) begin = total - cap;
    return (offset: begin, index: start - begin);
  }

  void _setWindow(int globalStart) {
    final w = queueWindow(_sourceTracks.length, globalStart);
    queueOffset = w.offset;
    queue = _sourceTracks.sublist(
        w.offset,
        (w.offset + queueCap).clamp(0, _sourceTracks.length));
    index = w.index;
    queueTotal = _sourceTracks.length;
  }
  Timer? _sleepTimer;
  int? sleepMinutes;

  /// Wall-clock deadline of the minute sleep timer, for the live
  /// countdown display. Null when no minute timer is set.
  DateTime? _sleepDeadline;

  /// 1s ticker that notifies listeners while any sleep option is
  /// active, so the countdown keeps moving even when playback is
  /// paused (position stream silent) or TTS is playing.
  Timer? _sleepTick;

  /// Remaining time on the minute sleep timer, null if not set.
  Duration? get sleepRemaining {
    final d = _sleepDeadline;
    if (d == null) return null;
    final r = d.difference(DateTime.now());
    return r.isNegative ? Duration.zero : r;
  }

  /// Remaining wall-clock time in the current episode (for the
  /// 播完本集 countdown), adjusted for playback speed. Null when
  /// duration is unknown (e.g. TTS).
  Duration? get episodeRemaining {
    if (isTts) return null;
    final dur = handler?.player.duration ??
        (current?.durationSec == null
            ? null
            : Duration(seconds: current!.durationSec!));
    if (dur == null) return null;
    final pos = handler?.player.position ?? Duration.zero;
    return episodeRemainingFor(dur, pos, speed: store.speed);
  }

  void _syncSleepTick() {
    final active = _sleepDeadline != null || sleepAfterEpisode;
    if (active && _sleepTick == null) {
      _sleepTick = Timer.periodic(
          const Duration(seconds: 1), (_) => notifyListeners());
    } else if (!active) {
      _sleepTick?.cancel();
      _sleepTick = null;
    }
  }

  /// Sleep option 播完本集: stop when the episode that was current
  /// when the option was set finishes; do not auto-advance.
  bool sleepAfterEpisode = false;
  String? _sleepAfterTrackId;
  Timer? _progressTimer;
  // Interruption watchdog state.
  Duration? _lastAdvancePos;
  DateTime? _lastAdvanceAt;
  bool _reconnecting = false;
  int _reconnectAttempt = 0;
  bool get reconnecting => _reconnecting;

  // TTS state
  final FlutterTts _tts = FlutterTts();
  TextBook? ttsBook;
  int ttsChapter = 0;
  bool ttsPlaying = false;
  int _ttsChunk = 0;
  List<({String speaker, String text})> _ttsChunks = [];
  List<Map<String, String>> _ttsVoices = [];

  /// Injectable for tests; defaults to the real audio_service init.
  final Future<EarHandler> Function()? _audioInit;

  /// Injectable for tests; defaults to the real Range probe.
  final AudioProbeFn? _audioProbe;

  /// Injectable for tests: replaces the real audio/TTS start so
  /// queue-window behaviour can be exercised without a device.
  final Future<void> Function(Track)? _trackStarter;

  /// Injectable for tests: builds the 精选 continuation queue when
  /// the current list finishes. Defaults to [featuredContinuation].
  final Future<List<Track>> Function()? _continuation;
  int _continueRound = 0;
  bool _continuing = false;
  bool get continuing => _continuing;

  /// Non-null when audio init failed/timed out. The UI shows this
  /// honestly with a retry button; the app itself must still open.
  String? initError;

  /// Last playback failure, shown in UI. On failure the queue is
  /// rolled back so the mini bar never shows a track that is not
  /// actually playing (screenshot mismatch bug).
  String? lastError;

  /// Ring-buffer diagnostics (resolve/play/switch stages), shown in
  /// the player error banner so failures are never silent and the
  /// user can copy them to us. No URLs with signatures, no keys.
  final List<String> diagnostics = [];
  void diag(String msg) {
    final now = DateTime.now();
    final ts = '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    diagnostics.add('[$ts] $msg');
    if (diagnostics.length > 30) diagnostics.removeAt(0);
  }

  bool get audioReady => handler != null;

  /// True while a track is being loaded (setAudioSource in flight).
  /// The now-playing page shows [loadingTrack] + a spinner instead of
  /// a blank page; playTracks also notifies immediately so the mini
  /// bar appears before the network load finishes.
  bool loading = false;
  Track? loadingTrack;

  PlayerController(this.store,
      {this._audioInit, this._audioProbe, this._trackStarter, this._continuation}) {
    headerProxy.onDiag = diag;
  }

  AudioPlayer get _p => handler!.player;
  Track? get current =>
      (index >= 0 && index < queue.length) ? queue[index] : null;
  bool get isTts => current?.source == TrackSource.text;
  bool get playing => isTts ? ttsPlaying : (handler?.player.playing ?? false);

  /// Never throws and never hangs startup: audio_service / TTS init
  /// are time-boxed; failure lands in [initError] for the UI to show.
  Future<void> init() async {
    if (handler != null) return;
    try {
      handler =
          await (_audioInit?.call() ??
                  AudioService.init(
                    builder: () => EarHandler(),
                    config: const AudioServiceConfig(
                      androidNotificationChannelId:
                          'com.lnjianlong.earstash.audio',
                      androidNotificationChannelName: 'Earstash playback',
                      androidNotificationOngoing: true,
                      androidStopForegroundOnPause: true,
                    ),
                  ))
              .timeout(const Duration(seconds: 10));
      initError = null;
    } catch (e) {
      handler = null;
      initError = '$e';
      notifyListeners();
      return;
    }
    _p.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) _onCompleted();
    });
    _p.playingStream.listen((_) => notifyListeners());
    _p.positionStream.listen((pos) {
      if (_lastAdvancePos == null || pos != _lastAdvancePos) {
        _lastAdvancePos = pos;
        _lastAdvanceAt = DateTime.now();
        _reconnectAttempt = 0;
      }
      notifyListeners();
      _checkTrackEnd(pos);
    });
    // Mid-playback network error: reconnect at the saved position
    // instead of dying silently (frequent-interruption fix).
    _p.playbackEventStream.listen((_) {}, onError: (Object e) {
      diag('playback error, reconnecting: $e');
      unawaited(_reconnect('error'));
    });
    try {
      // No TTS engine on some Android devices: don't let it block.
      await _tts.setSpeechRate(0.5).timeout(const Duration(seconds: 5));
    } catch (_) {}
    _tts.setCompletionHandler(_onTtsChunkDone);
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
      // Position stream goes silent when parked at the end; the
      // timer still gets a chance to run the end watchdog.
      if (handler != null && !isTts) {
        _checkTrackEnd(_p.position);
        if (shouldReconnect(
          playing: _p.playing,
          buffering:
              _p.processingState == ProcessingState.buffering ||
                  _p.processingState == ProcessingState.loading,
          position: _p.position,
          lastPosition: _lastAdvancePos,
          now: DateTime.now(),
          lastAdvanceAt: _lastAdvanceAt,
          duration: _p.duration,
          reconnecting: _reconnecting,
        )) {
          diag('stall watchdog: position stuck ${_p.position}');
          unawaited(_reconnect('stall'));
        }
      }
    });
    notifyListeners();
  }

  Future<void> retryInit() => init();

  void clearLastError() {
    lastError = null;
    notifyListeners();
  }

  /// Returns true only when the track actually started. Callers must
  /// not push the now-playing page on false: the queue is rolled
  /// back, so that page would have nothing to show (blank page bug).
  Future<bool> playTracks(
    List<Track> tracks,
    int start, {
    bool resume = true,
  }) async {
    loading = true;
    loadingTrack = (start >= 0 && start < tracks.length) ? tracks[start] : null;
    notifyListeners();
    final prevQueue = queue, prevIndex = index;
    final prevTotal = queueTotal, prevOffset = queueOffset;
    final prevSource = _sourceTracks;
    _sourceTracks = List.of(tracks);
    _setWindow(start);
    var ok = false;
    try {
      await _startCurrent(resume: resume);
      lastError = null;
      ok = current != null;
    } catch (e) {
      final failedUri = loadingTrack == null
          ? null
          : Uri.tryParse(loadingTrack!.uri.trim());
      queue = prevQueue;
      index = prevIndex;
      queueTotal = prevTotal;
      queueOffset = prevOffset;
      _sourceTracks = prevSource;
      lastError = PlaybackProbe.friendlyError(e, uri: failedUri);
    } finally {
      loading = false;
      loadingTrack = null;
    }
    notifyListeners();
    return ok;
  }

  /// Reconnect after interruption: keep queue/index, reload the
  /// current track (re-resolving signed URLs when possible) and
  /// seek back to where it stopped. Backoff-capped; final failure
  /// surfaces in [lastError] instead of silent death.
  Future<void> _reconnect(String why) async {
    if (_reconnecting || current == null || isTts) return;
    final delay = reconnectDelay(_reconnectAttempt);
    if (delay == null) {
      lastError = PlaybackProbe.friendlyError(
          TimeoutException('reconnect exhausted'));
      notifyListeners();
      return;
    }
    _reconnecting = true;
    _reconnectAttempt++;
    final pos = handler?.player.position ?? Duration.zero;
    if (pos > Duration.zero) _saveProgress();
    diag('reconnect attempt $_reconnectAttempt ($why) at $pos in $delay');
    notifyListeners();
    try {
      await Future<void>.delayed(delay);
      await _startCurrent(resume: true);
      if (pos > Duration.zero && handler != null) {
        await handler!.player.seek(pos);
      }
      await handler?.player.play();
      lastError = null;
      _lastAdvanceAt = DateTime.now();
    } catch (e) {
      diag('reconnect failed: $e');
      _reconnecting = false;
      unawaited(_reconnect(why));
      return;
    }
    _reconnecting = false;
    notifyListeners();
  }

  /// Delay before cache-while-play starts pulling: playback
  /// gets the network to itself for the burst/buffer-fill
  /// phase (and a quick skip never starts a download at all).
  static const cacheWhilePlayDelay = Duration(seconds: 15);

  /// Track ids with a cache-while-play download in flight:
  /// reconnects restart playback and must not stack parallel
  /// downloads of the same episode onto the same .part file.
  final _cachingIds = <String>{};

  /// Cache-while-play: after a remote track starts, download it
  /// (and only it) into the offline cache in the background, so
  /// the next interruption / replay is local. The pull is
  /// delayed, paced at most at playback rate (never full
  /// speed — that competed with playback and tripped CDN
  /// throttling), and aborted if the user switches away.
  /// Failures are silent diagnostics only; playback is never
  /// blocked on caching.
  void _cacheWhilePlaying(Track t) {
    final uri = Uri.tryParse(t.uri.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return;
    }
    if (!_cachingIds.add(t.id)) return;
    unawaited(() async {
      try {
        await Future<void>.delayed(cacheWhilePlayDelay);
        if (current?.id != t.id) return;
        final cache = OfflineCache(folderPath: store.cacheDir);
        if (await cache.lookup(t) != null) return;
        await cache.cacheTrack(
          t,
          background: true,
          speed: store.speed,
          shouldContinue: () => current?.id == t.id,
        );
        diag('cache-while-play done ${t.id}');
      } catch (e) {
        diag('cache-while-play skipped: $e');
      } finally {
        _cachingIds.remove(t.id);
      }
    }());
  }

  Future<void> _startCurrent({bool resume = true}) async {
    var t = current;
    if (t == null) return;
    // Offline cache wins: a cached episode plays locally with no
    // network and no re-resolving an expired signed URL.
    final cached = await OfflineCache(folderPath: store.cacheDir).lookup(t);
    if (cached != null) {
      diag('offline cache hit ${t.id}');
      await _startTrack(cached, resume: resume);
      return;
    }
    // Lazy queue track (Bilibili part/collection episode): resolve
    // its signed URL only now, so queueing 100 parts neither fires
    // 100 playurl calls nor lets URLs expire before their turn.
    var justResolved = false;
    if (t.uri.trim().isEmpty && t.sourceUrl != null) {
      t = await _resolveLazy(t);
      justResolved = true;
    }
    try {
      await _startTrack(t, resume: resume);
      _cacheWhilePlaying(t);
    } catch (e) {
      if (t.sourceUrl == null || t.uri.trim().isEmpty) rethrow;
      // Fresh lazy resolve already probed the whole mirror chain;
      // re-resolving identically just re-rolls the same 403 and
      // invites risk control (device log: resolve twice, same
      // failure). Only retry after dropping the guest fingerprint
      // so mirror assignment can change; stale restored links
      // re-resolve directly.
      if (justResolved) LinkResolver.resetBiliGuest();
      diag('re-resolve after start failure: $e');
      final fresh = await _resolveLazy(t);
      await _startTrack(fresh, resume: resume);
      _cacheWhilePlaying(fresh);
    }
  }

  Future<Track> _resolveLazy(Track t) async {
    diag('resolve ${t.id} ${t.title}');
    final resolved = LinkResolver.isBiliPartId(t.id)
        ? await LinkResolver.resolveBiliPart(t)
        : await LinkResolver.resolve(t.sourceUrl!);
    // Keep queue identity/title/numbering; take fresh uri+headers.
    final merged = Track(
      id: t.id,
      title: t.title,
      subtitle: t.subtitle,
      uri: resolved.uri,
      artwork: t.artwork ?? resolved.artwork,
      source: t.source,
      durationSec: t.durationSec ?? resolved.durationSec,
      headers: resolved.headers.isEmpty ? t.headers : resolved.headers,
      sourceUrl: t.sourceUrl,
      fallbackUris: resolved.fallbackUris,
    );
    final gi = globalIndex;
    if (gi >= 0 && gi < _sourceTracks.length) _sourceTracks[gi] = merged;
    if (index >= 0 && index < queue.length) queue[index] = merged;
    return merged;
  }

  Future<void> _startTrack(Track t, {bool resume = true}) async {
    _startGen++;
    _endStallSince = null;
    _endStallPos = null;
    store.touchRecent(t);
    if (_trackStarter != null) {
      await _trackStarter(t);
      await store.save();
      notifyListeners();
      return;
    }
    if (t.source == TrackSource.text) {
      await handler?.pause();
      final book = store.books.where((b) => b.id == t.bookId).firstOrNull;
      if (book == null) throw StateError('text book not found');
      ttsBook = book;
      ttsChapter = t.chapterIndex ?? 0;
      _ttsChunks = _chunkDialogue(book.chapterTexts[ttsChapter]);
      _ttsChunk = 0;
      if (resume) {
        final p = store.progress[t.id];
        if (p != null) {
          _ttsChunk = p.positionSec.clamp(0, _ttsChunks.length - 1);
        }
      }
      await _speakChunk();
    } else {
      if (handler == null) {
        // Audio not ready (init failed/still running): try once more,
        // then surface the error instead of crashing on handler!.
        await init();
        if (handler == null) {
          throw StateError(initError ?? 'audio not ready');
        }
      }
      await _tts.stop();
      ttsPlaying = false;
      final rawUri = Uri.tryParse(t.uri.trim());
      final isRemote =
          rawUri != null &&
          (rawUri.scheme == 'http' || rawUri.scheme == 'https');
      Uri? playUri;
      final candidates = <({Uri uri, Map<String, String> headers})>[];
      if (isRemote) {
        // Probe the candidate CHAIN (primary + backup mirrors +
        // other tiers), not just the primary: one bilivideo mirror
        // 403ing for this egress must fall through to the akamai
        // backup / next tier instead of failing the episode
        // (2026-12-18 鬼吹灯 ep2: mirrorhw 403, backups unprobed).
        final chain = <Uri>[
          rawUri,
          for (final fb in t.fallbackUris)
            if (Uri.tryParse(fb) != null) Uri.parse(fb),
        ];
        ({Uri uri, Map<String, String> headers})? resolvedOrNull;
        Object? probeErr;
        for (final u in chain) {
          try {
            resolvedOrNull = await PlaybackProbe.resolve(
              u,
              t.headers,
              probe: _audioProbe,
            );
            diag('probe ok ${u.host}');
            break;
          } catch (e) {
            diag('probe fail ${u.host}: $e');
            probeErr = e;
          }
        }
        if (resolvedOrNull == null) throw probeErr!;
        final resolved = resolvedOrNull;
        playUri = resolved.uri;
        // Windows backend drops headers: route signed CDNs through
        // the loopback proxy ONLY — a direct candidate there is a
        // guaranteed 403/hang that burned another 20s per switch.
        final proxied = Platform.isWindows &&
            HeaderProxy.needsProxy(resolved.uri, resolved.headers);
        if (proxied) {
          candidates.add((
            uri: await headerProxy.wrap(resolved.uri, resolved.headers,
                durationSec: t.durationSec, speed: store.speed),
            headers: const <String, String>{},
          ));
          for (final fb in t.fallbackUris.where((f) => f != resolved.uri.toString()).take(3)) {
            final fbu = Uri.tryParse(fb);
            if (fbu != null) {
              candidates.add((
                uri: await headerProxy.wrap(fbu, resolved.headers,
                    durationSec: t.durationSec, speed: store.speed),
                headers: const <String, String>{},
              ));
            }
          }
        } else {
          candidates.add(resolved);
          for (final fb in t.fallbackUris.where((f) => f != resolved.uri.toString()).take(3)) {
            final fbu = Uri.tryParse(fb);
            if (fbu != null) {
              candidates.add((uri: fbu, headers: resolved.headers));
            }
          }
        }
        final jt = PlaybackProbe.unwrapJt(rawUri);
        if (!proxied && jt != null && jt != resolved.uri) {
          candidates.add((uri: jt, headers: resolved.headers));
        }
        if (!proxied && rawUri != resolved.uri && rawUri != jt) {
          candidates.add((uri: rawUri, headers: resolved.headers));
        }
        // Cleartext http loads are refused by some backends even
        // when the probe passes; https upgrade as last candidate.
        if (resolved.uri.scheme == 'http') {
          final up = PlaybackProbe.httpsUpgrade(resolved.uri);
          if (!candidates.any((c) => c.uri == up)) {
            candidates.add((uri: up, headers: resolved.headers));
          }
        }
      }
      handler!.mediaItem.add(
        MediaItem(
          id: t.id,
          title: t.title,
          artist: t.subtitle,
          artUri: t.artwork == null ? null : Uri.tryParse(t.artwork!),
          duration: t.durationSec == null
              ? null
              : Duration(seconds: t.durationSec!),
        ),
      );
      try {
        if (candidates.isEmpty) {
          await _p
              .setAudioSource(AudioSource.file(t.uri.trim()))
              .timeout(PlaybackProbe.loadTimeout);
        } else {
          Object? lastErr;
          var loaded = false;
          for (final c in candidates) {
            try {
              diag('load ${c.uri.host} ${t.title}');
              await _p
                  .setAudioSource(AudioSource.uri(c.uri, headers: c.headers))
                  .timeout(const Duration(seconds: 12));
              playUri = c.uri;
              loaded = true;
              break;
            } catch (e) {
              diag('load failed ${c.uri.host}: $e');
              lastErr = e;
              unawaited(_p.stop().catchError((_) {}));
            }
          }
          if (!loaded) throw lastErr ?? StateError('load failed');
        }
        await _p.setSpeed(store.speed);
        if (resume) {
          final p = store.progress[t.id];
          if (p != null && !p.finished && p.positionSec > 3) {
            await _p.seek(Duration(seconds: p.positionSec));
          }
        }
        await handler!.play();
      } on TimeoutException catch (e) {
        // Don't leave a half-loading source to start on its own.
        unawaited(_p.stop().catchError((_) {}));
        throw PlaybackException(
          PlaybackProbe.friendlyError(e, uri: playUri, loadTimeout: true),
        );
      } catch (e) {
        throw PlaybackException(PlaybackProbe.friendlyError(e, uri: playUri));
      }
    }
    await store.save();
    notifyListeners();
  }

  /// Dialogue chapters keep A/B speakers per chunk; plain text is
  /// single-voice (speaker 'A'). Long lines split at sentences.
  List<({String speaker, String text})> _chunkDialogue(String text) {
    final lines = Dialogue.parseScript(text);
    if (lines.isEmpty) {
      return [for (final c in _chunk(text)) (speaker: 'A', text: c)];
    }
    final out = <({String speaker, String text})>[];
    for (final l in lines) {
      for (final c in _chunk(l.text)) {
        out.add((speaker: l.speaker, text: c));
      }
    }
    return out;
  }

  List<String> _chunk(String text) {
    final parts = text
        .split(RegExp(r'(?<=[。！？.!?…])\s*'))
        .where((e) => e.trim().isNotEmpty)
        .toList();
    final out = <String>[];
    var buf = '';
    for (final p in parts) {
      if (buf.length + p.length > 180 && buf.isNotEmpty) {
        out.add(buf);
        buf = '';
      }
      buf += p;
    }
    if (buf.isNotEmpty) out.add(buf);
    return out.isEmpty ? [text] : out;
  }

  Future<void> _speakChunk() async {
    if (_ttsChunk >= _ttsChunks.length) {
      await next();
      return;
    }
    ttsPlaying = true;
    notifyListeners();
    final chunk = _ttsChunks[_ttsChunk];
    final zh = RegExp(r'[\u4e00-\u9fff]').hasMatch(chunk.text);
    await _tts.setLanguage(zh ? 'zh-CN' : 'en-US');
    await _applyVoice(chunk.speaker, zh);
    await _tts.speak(chunk.text);
  }

  /// Dual voice: two distinct system voices for the language when
  /// available; otherwise pitch-shift B so hosts still differ.
  Future<void> _applyVoice(String speaker, bool zh) async {
    try {
      if (_ttsVoices.isEmpty) {
        final raw = await _tts.getVoices;
        if (raw is List) {
          _ttsVoices = [
            for (final v in raw)
              if (v is Map) v.map((k, val) => MapEntry('$k', '$val')),
          ];
        }
      }
      final want = zh ? 'zh' : 'en';
      final match = _ttsVoices
          .where((v) => (v['locale'] ?? '').toLowerCase().startsWith(want))
          .toList();
      if (match.length >= 2) {
        await _tts.setVoice(match[speaker == 'B' ? 1 : 0]);
        await _tts.setPitch(1.0);
        return;
      }
    } catch (_) {}
    await _tts.setPitch(speaker == 'B' ? 0.82 : 1.0);
  }

  void _onTtsChunkDone() {
    if (!ttsPlaying) return;
    _ttsChunk++;
    _saveProgress();
    if (_ttsChunk >= _ttsChunks.length) {
      if (consumeSleepAfterEpisode(current?.id)) {
        ttsPlaying = false;
        _tts.stop();
        notifyListeners();
      } else {
        next();
      }
    } else {
      _speakChunk();
    }
  }

  Future<void> toggle() async {
    if (isTts) {
      if (ttsPlaying) {
        ttsPlaying = false;
        await _tts.stop();
        _saveProgress();
      } else {
        await _speakChunk();
      }
    } else if (handler == null) {
      await init();
      if (handler != null) await handler!.play();
    } else if (_p.playing) {
      notifyListeners();
      await handler!.pause();
      _saveProgress();
    } else {
      notifyListeners();
      try {
        await handler!.play();
        lastError = null;
      } catch (e) {
        lastError = PlaybackProbe.friendlyError(
          e,
          uri: current == null ? null : Uri.tryParse(current!.uri.trim()),
        );
      }
    }
    notifyListeners();
  }

  bool _switching = false;
  // End-of-track guard: just_audio_windows sometimes parks at
  // position == duration without ever emitting completed (Bilibili
  // ep2/43 screenshot, 2026-12-18), so auto-next never fired.
  // Position watchdog + completed event share one once-per-start
  // latch, reset by every successful track start.
  int _startGen = 0;
  int _endHandledGen = -1;
  DateTime? _endStallSince;
  Duration? _endStallPos;

  /// Next/previous with re-entry guard (double-tap used to race two
  /// loads) and failure recovery: a failed switch restores the old
  /// index AND reloads the old track at its saved position, instead
  /// of leaving a stopped player showing the old title.
  /// Jump to a global (full-list) index, sliding the queue window
  /// when the target is outside the current page. Failure restores
  /// the previous window/index and reloads the old track.
  Future<bool> playQueueAt(int globalTarget) =>
      _switchToGlobal(globalTarget);

  Future<bool> _switchToGlobal(int target) async {
    final all = queueTracks;
    if (_switching || target < 0 || target >= all.length) return false;
    if (_sourceTracks.isEmpty) _sourceTracks = List.of(queue);
    // Manual switch: 播完本集 was bound to the previous episode.
    sleepAfterEpisode = false;
    _sleepAfterTrackId = null;
    _syncSleepTick();
    _switching = true;
    final prevQueue = queue, prevIndex = index, prevOffset = queueOffset;
    _setWindow(target);
    loading = true;
    loadingTrack = current;
    notifyListeners();
    var ok = false;
    try {
      await _startCurrent(resume: false);
      lastError = null;
      ok = true;
    } catch (e) {
      diag('switch to ${target + 1} failed: $e');
      final failedUri = Uri.tryParse(all[target].uri.trim());
      queue = prevQueue;
      index = prevIndex;
      queueOffset = prevOffset;
      // Reload the old episode only if it wasn't finished —
      // resuming a completed episode seeks to its end, fires
      // completed again, and loops auto-next forever.
      final prev = current;
      final prevProgress = prev == null ? null : store.progress[prev.id];
      if (prevProgress == null || !prevProgress.finished) {
        try {
          await _startCurrent(resume: true);
        } catch (_) {}
      }
      lastError = PlaybackProbe.friendlyError(e, uri: failedUri);
    } finally {
      loading = false;
      loadingTrack = null;
      _switching = false;
    }
    notifyListeners();
    return ok;
  }

  Future<void> next({bool auto = false}) async {
    if (hasNext) {
      var target = globalIndex + 1;
      var ok = await _switchToGlobal(target);
      // Auto-next must not die on one broken episode (expired
      // signed link / risk control): skip forward up to 3.
      var skips = 0;
      while (auto && !ok && skips < 3 && target + 1 < queueTracks.length) {
        target++;
        skips++;
        diag('auto-next skip to ${target + 1}');
        ok = await _switchToGlobal(target);
      }
    } else if (await _continueWithFeatured()) {
      return;
    } else {
      // Queue truly ended with nothing to continue: a minute sleep
      // timer must not keep counting down in silence (queue=1
      // finished, 13:02 left, screenshot 2026-12-21).
      _clearSleepTimer();
      ttsPlaying = false;
      try {
        await _tts.stop();
      } catch (_) {}
      notifyListeners();
    }
  }

  /// 全部列表播完 -> 自动转精选: build a continuation queue from
  /// the personalized featured picks (latest episode each) and play
  /// it; its end continues again with the next rotation. A minute
  /// sleep timer does NOT block this: the timer is how long the
  /// user wants to keep listening, so continuation fills it and
  /// the timer still pauses playback when it expires (queue=1
  /// ended 13min early and sat silent, screenshot 2026-12-21).
  /// 播完本集 still stops (handled before next()). Can be turned
  /// off in Settings. Returns false = nothing to continue with
  /// (offline / all feeds failed): stop honestly, timer cleared
  /// by the caller.
  Future<bool> _continueWithFeatured() async {
    if (_continuing || !store.autoContinueFeatured) return false;
    if (sleepAfterEpisode) return false;
    if (queueTracks.isEmpty) return false;
    final deadline = _sleepDeadline;
    _continuing = true;
    loading = true;
    notifyListeners();
    try {
      final tracks = await (_continuation?.call() ??
          featuredContinuation(store, round: _continueRound));
      if (tracks.isEmpty) return false;
      // Timer expired while fetching: don't start playing past it.
      if (deadline != null && !DateTime.now().isBefore(deadline)) {
        return false;
      }
      _continueRound++;
      final ok = await playTracks(tracks, 0, resume: false);
      if (ok && deadline != null && !DateTime.now().isBefore(deadline)) {
        // Crossed the deadline while loading: honour it now.
        ttsPlaying = false;
        try {
          await _tts.stop();
        } catch (_) {}
        await handler?.pause();
        _clearSleepTimer();
      }
      return ok;
    } catch (_) {
      return false;
    } finally {
      _continuing = false;
      loading = false;
      notifyListeners();
    }
  }

  /// Pure rotation (unit-tested): round r starts r*take into the
  /// picks, wrapping, so consecutive continuations don't repeat.
  static List<PresetFeed> continuationPicks(List<PresetFeed> picks,
      {required int round, int take = 8}) {
    if (picks.isEmpty) return const [];
    final start = (round * take) % picks.length;
    return [
      for (var i = 0; i < take && i < picks.length; i++)
        picks[(start + i) % picks.length],
    ];
  }

  /// Latest episode of each featured pick, fetched in parallel;
  /// feeds that fail are skipped, never fatal.
  static Future<List<Track>> featuredContinuation(Store store,
      {int round = 0}) async {
    final picks = featuredPicks(
      store.language,
      listenedFeedUrls: listenedFeedUrls(
        recent: store.recent,
        progress: store.progress,
        subscriptions: store.subscriptions,
      ),
      subscribedFeedUrls: {for (final s in store.subscriptions) s.feedUrl},
      limit: 24,
    );
    final chosen = continuationPicks(picks, round: round);
    final results = await Future.wait(chosen.map((p) async {
      try {
        final sub = await Rss.fetch(p.feedUrl);
        if (sub.episodes.isEmpty) return null;
        var ep = sub.episodes.first;
        for (final e in sub.episodes) {
          if (e.published != null &&
              (ep.published == null || e.published!.isAfter(ep.published!))) {
            ep = e;
          }
        }
        final tr = TranscriptRef.pick(ep.transcripts);
        return Track(
          id: ep.guid,
          title: ep.title,
          subtitle: '${L.t('featured')} · ${p.title}',
          uri: ep.audioUrl,
          artwork: ep.artwork ?? sub.artwork ?? p.artworkUrl,
          source: TrackSource.podcast,
          durationSec: ep.durationSec,
          transcriptUrl: tr?.url,
          transcriptType: tr?.type,
          published: ep.published,
        );
      } catch (_) {
        return null;
      }
    }));
    return results.whereType<Track>().toList();
  }

  Future<void> previous() async {
    if (hasPrevious) {
      await _switchToGlobal(globalIndex - 1);
    } else if (globalIndex == 0 && index == 0 && !isTts) {
      // First episode: previous restarts it (standard player habit).
      await seek(Duration.zero);
    }
  }

  Future<void> seek(Duration d) async {
    if (!isTts) await handler?.seek(d);
  }

  Future<void> setSpeed(double s) async {
    store.speed = s;
    if (handler != null) await _p.setSpeed(s);
    await _tts.setSpeechRate(0.5 * s);
    await store.save();
    notifyListeners();
  }

  /// Cancel the minute sleep timer + countdown ticker state.
  void _clearSleepTimer() {
    sleepMinutes = null;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDeadline = null;
    _syncSleepTick();
  }

  /// 播完本集: mutually exclusive with the minute timer.
  void setSleepAfterEpisode(bool on) {
    sleepAfterEpisode = on;
    _sleepAfterTrackId = on ? current?.id : null;
    if (on) {
      sleepMinutes = null;
      _sleepTimer?.cancel();
      _sleepTimer = null;
      _sleepDeadline = null;
    }
    _syncSleepTick();
    notifyListeners();
  }

  /// True (once) when [trackId] is the episode 播完本集 was set on;
  /// consumes the option so later episodes play normally.
  bool consumeSleepAfterEpisode(String? trackId) {
    if (!sleepAfterEpisode) return false;
    if (_sleepAfterTrackId != null && trackId != _sleepAfterTrackId) {
      return false;
    }
    sleepAfterEpisode = false;
    _sleepAfterTrackId = null;
    _syncSleepTick();
    return true;
  }

  void setSleep(int? minutes) {
    sleepAfterEpisode = false;
    _sleepAfterTrackId = null;
    sleepMinutes = minutes;
    _sleepTimer?.cancel();
    _sleepDeadline =
        minutes == null ? null : DateTime.now().add(Duration(minutes: minutes));
    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        if (isTts) {
          ttsPlaying = false;
          await _tts.stop();
        } else {
          await handler?.pause();
        }
        sleepMinutes = null;
        _sleepDeadline = null;
        _syncSleepTick();
        _saveProgress();
        notifyListeners();
      });
    }
    _syncSleepTick();
    notifyListeners();
  }

  /// Position watchdog for a missing completed event: at (or
  /// stalled within 2s of) the end while playing, treat as
  /// completed. Pure decision in [trackEndedAt] for tests.
  void _checkTrackEnd(Duration pos) {
    if (_switching || loading || isTts || handler == null) return;
    if (!_p.playing) return;
    final dur = _p.duration ??
        (current?.durationSec == null
            ? null
            : Duration(seconds: current!.durationSec!));
    if (dur == null || dur <= Duration.zero) return;
    final now = DateTime.now();
    if (_endStallPos == null || pos != _endStallPos) {
      _endStallPos = pos;
      _endStallSince = now;
    }
    final stalled = now.difference(_endStallSince ?? now);
    if (trackEndedAt(pos, dur, stalledFor: stalled)) {
      diag('end watchdog pos=${pos.inSeconds}/${dur.inSeconds}');
      _onCompleted();
    }
  }

  void _onCompleted() {
    if (_endHandledGen == _startGen) return;
    _endHandledGen = _startGen;
    final t = current;
    if (t != null && t.durationSec != null) {
      store.setProgress(t.id, t.durationSec!, t.durationSec);
    }
    if (consumeSleepAfterEpisode(t?.id)) {
      // 播完本集: stop here, no auto-next.
      handler?.pause();
      store.save();
      notifyListeners();
      return;
    }
    diag('completed ${t?.title} -> auto-next');
    next(auto: true);
  }

  void _saveProgress() {
    final t = current;
    if (t == null) return;
    if (isTts) {
      store.setProgress(t.id, _ttsChunk, _ttsChunks.length);
    } else {
      if (handler == null) return;
      if (_p.processingState == ProcessingState.idle) return;
      store.setProgress(
        t.id,
        _p.position.inSeconds,
        _p.duration?.inSeconds ?? t.durationSec,
      );
    }
    store.save();
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _sleepTick?.cancel();
    _progressTimer?.cancel();
    super.dispose();
  }
}

/// Pure sleep-timer custom input parsing (unit-tested): 1..720 min.
int? parseSleepMinutes(String input) {
  final m = int.tryParse(input.trim());
  if (m == null || m < 1 || m > 720) return null;
  return m;
}

/// Pure episode-remaining calculation (unit-tested): wall-clock time
/// until the episode ends at [speed]x; never negative.
Duration episodeRemainingFor(Duration duration, Duration position,
    {double speed = 1.0}) {
  final left = duration - position;
  if (left <= Duration.zero) return Duration.zero;
  final s = speed <= 0 ? 1.0 : speed;
  return Duration(microseconds: (left.inMicroseconds / s).round());
}

/// Pure countdown formatting (unit-tested): m:ss, or h:mm:ss past an
/// hour. Rounds up so a fresh 15-minute timer reads 15:00, not 14:59.
String formatCountdown(Duration d) {
  final total = (d.inMilliseconds + 999) ~/ 1000;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final sec = (total % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

/// Pure end-of-track decision (unit-tested): ended when position
/// reaches the last 800ms, or stalls (no advance) within the last
/// 2s for at least 3s — the Windows backend parking at the end
/// without a completed event.
bool trackEndedAt(Duration pos, Duration dur,
    {Duration stalledFor = Duration.zero}) {
  if (dur <= Duration.zero || pos <= Duration.zero) return false;
  final left = dur - pos;
  if (left <= const Duration(milliseconds: 800)) return true;
  return left <= const Duration(seconds: 2) &&
      stalledFor >= const Duration(seconds: 3);
}
