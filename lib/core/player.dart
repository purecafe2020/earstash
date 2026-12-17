import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';

import 'dialogue.dart';
import 'models.dart';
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
    playbackState.add(playbackState.value.copyWith(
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
    ));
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

class PlayerController extends ChangeNotifier {
  final Store store;
  EarHandler? handler;
  List<Track> queue = [];
  int index = -1;
  // Honest queue accounting when the source list is huge (e.g. a
  // 3066-episode feed): we queue a window, and say so.
  int queueTotal = 0;
  int queueOffset = 0;
  static const queueCap = 100;
  bool get queueCapped => queueTotal > queue.length;
  Timer? _sleepTimer;
  int? sleepMinutes;
  Timer? _progressTimer;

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

  /// Non-null when audio init failed/timed out. The UI shows this
  /// honestly with a retry button; the app itself must still open.
  String? initError;
  /// Last playback failure, shown in UI. On failure the queue is
  /// rolled back so the mini bar never shows a track that is not
  /// actually playing (screenshot mismatch bug).
  String? lastError;
  bool get audioReady => handler != null;

  /// True while a track is being loaded (setAudioSource in flight).
  /// The now-playing page shows [loadingTrack] + a spinner instead of
  /// a blank page; playTracks also notifies immediately so the mini
  /// bar appears before the network load finishes.
  bool loading = false;
  Track? loadingTrack;

  PlayerController(this.store, {this._audioInit});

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
      handler = await (_audioInit?.call() ??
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
    _p.positionStream.listen((_) => notifyListeners());
    try {
      // No TTS engine on some Android devices: don't let it block.
      await _tts.setSpeechRate(0.5).timeout(const Duration(seconds: 5));
    } catch (_) {}
    _tts.setCompletionHandler(_onTtsChunkDone);
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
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
  Future<bool> playTracks(List<Track> tracks, int start,
      {bool resume = true}) async {
    loading = true;
    loadingTrack =
        (start >= 0 && start < tracks.length) ? tracks[start] : null;
    notifyListeners();
    final prevQueue = queue, prevIndex = index;
    final prevTotal = queueTotal, prevOffset = queueOffset;
    queueTotal = tracks.length;
    if (tracks.length > queueCap) {
      // Window around the tapped episode: a little history, mostly
      // what's next. The full list stays in the subscription.
      var begin = start - 10;
      if (begin < 0) begin = 0;
      if (begin + queueCap > tracks.length) {
        begin = tracks.length - queueCap;
      }
      queueOffset = begin;
      queue = tracks.sublist(begin, begin + queueCap);
      index = start - begin;
    } else {
      queueOffset = 0;
      queue = tracks;
      index = start;
    }
    var ok = false;
    try {
      await _startCurrent(resume: resume);
      lastError = null;
      ok = current != null;
    } catch (e) {
      queue = prevQueue;
      index = prevIndex;
      queueTotal = prevTotal;
      queueOffset = prevOffset;
      lastError = '$e';
    } finally {
      loading = false;
      loadingTrack = null;
    }
    notifyListeners();
    return ok;
  }

  Future<void> _startCurrent({bool resume = true}) async {
    final t = current;
    if (t == null) return;
    store.touchRecent(t);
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
        if (p != null) _ttsChunk = p.positionSec.clamp(0, _ttsChunks.length - 1);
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
      final isFile = !t.uri.startsWith('http');
      final source = isFile
          ? AudioSource.file(t.uri)
          : AudioSource.uri(Uri.parse(t.uri), headers: t.headers);
      handler!.mediaItem.add(MediaItem(
        id: t.id,
        title: t.title,
        artist: t.subtitle,
        artUri: t.artwork == null ? null : Uri.tryParse(t.artwork!),
        duration: t.durationSec == null
            ? null
            : Duration(seconds: t.durationSec!),
      ));
      await _p.setAudioSource(source);
      await _p.setSpeed(store.speed);
      if (resume) {
        final p = store.progress[t.id];
        if (p != null && !p.finished && p.positionSec > 3) {
          await _p.seek(Duration(seconds: p.positionSec));
        }
      }
      await handler!.play();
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
      next();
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
        lastError = '$e';
      }
    }
    notifyListeners();
  }

  Future<void> next() async {
    if (index + 1 < queue.length) {
      final prev = index;
      index++;
      try {
        await _startCurrent(resume: false);
        lastError = null;
      } catch (e) {
        index = prev;
        lastError = '$e';
        notifyListeners();
      }
    } else {
      ttsPlaying = false;
      await _tts.stop();
      notifyListeners();
    }
  }

  Future<void> previous() async {
    if (index > 0) {
      final prev = index;
      index--;
      try {
        await _startCurrent(resume: false);
        lastError = null;
      } catch (e) {
        index = prev;
        lastError = '$e';
        notifyListeners();
      }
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

  void setSleep(int? minutes) {
    sleepMinutes = minutes;
    _sleepTimer?.cancel();
    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        if (isTts) {
          ttsPlaying = false;
          await _tts.stop();
        } else {
          await handler?.pause();
        }
        sleepMinutes = null;
        _saveProgress();
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void _onCompleted() {
    final t = current;
    if (t != null && t.durationSec != null) {
      store.setProgress(t.id, t.durationSec!, t.durationSec);
    }
    next();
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
          t.id, _p.position.inSeconds, _p.duration?.inSeconds ?? t.durationSec);
    }
    store.save();
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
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
