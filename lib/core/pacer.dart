import 'dart:async';
import 'dart:math' as math;

/// Playback-paced rate limiting (anti full-speed pull).
///
/// Pulling a whole episode at line speed is what gets signed
/// CDNs (googlevideo especially) to throttle / 403: the server
/// sees a downloader, not a player. So every pull we control is
/// paced to playback instead:
///
/// - playback (header proxy): burst for a fast start / seek,
///   then ~2x the estimated audio bitrate, so the buffer stays
///   ahead of the playhead but the average pull rate looks like
///   listening, not ripping. When delivery would run further
///   ahead, [TokenBucketPacer.acquire] simply waits — that wait
///   back-pressures the upstream socket, so we also stop
///   *pulling* while ahead, not just stop delivering.
/// - cache-while-play: at most 1x playback rate (slower than
///   the playback pull, delayed start in the player), so the
///   background copy can never starve or outrun playback.
/// - explicit user cache download: faster, but still capped —
///   a user tapping "cache" must not turn into a full-speed
///   rip either, especially from throttling-prone CDNs.
///
/// The pacer and the rate estimates are pure (injectable clock /
/// sleeper) and unit-tested; callers only slice bytes through
/// [paced].

/// Delivery slice: small enough that pacing waits stay short
/// (~0.5s at 256kbps) and a paused/aborted consumer is noticed
/// quickly, large enough to not churn the socket.
const paceSliceBytes = 16 * 1024;

typedef PacerFactory = TokenBucketPacer Function({
  required int bytesPerSecond,
  required int burstBytes,
});

TokenBucketPacer defaultPacer({
  required int bytesPerSecond,
  required int burstBytes,
}) => TokenBucketPacer(bytesPerSecond: bytesPerSecond, burstBytes: burstBytes);

/// Token bucket: [burstBytes] may pass instantly (fast start /
/// seek), afterwards bytes pass at [bytesPerSecond] sustained.
/// Idle time refills the bucket up to the burst cap, so a pause
/// earns one fresh burst, never an unbounded credit.
class TokenBucketPacer {
  TokenBucketPacer({
    required this.bytesPerSecond,
    required this.burstBytes,
    DateTime Function()? now,
    Future<void> Function(Duration)? sleep,
  }) : _now = now ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed,
       _tokens = burstBytes.toDouble(),
       _lastRefill = (now ?? DateTime.now)() {
    assert(bytesPerSecond > 0);
    assert(burstBytes > 0);
  }

  final int bytesPerSecond;
  final int burstBytes;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;

  double _tokens;
  DateTime _lastRefill;

  void _refill() {
    final now = _now();
    final elapsedUs = now.difference(_lastRefill).inMicroseconds;
    if (elapsedUs <= 0) return;
    _lastRefill = now;
    _tokens = math.min(
      burstBytes.toDouble(),
      _tokens + bytesPerSecond * elapsedUs / Duration.microsecondsPerSecond,
    );
  }

  bool _canPass(int bytes) =>
      _tokens >= bytes || (bytes > burstBytes && _tokens >= burstBytes);

  /// How long [acquire] would wait for [bytes] right now.
  /// Pure apart from the refill bookkeeping; tested directly.
  Duration waitFor(int bytes) {
    if (bytes <= 0) return Duration.zero;
    _refill();
    if (_canPass(bytes)) return Duration.zero;
    final need = math.min(bytes, burstBytes) - _tokens;
    final us = (need * Duration.microsecondsPerSecond / bytesPerSecond).ceil();
    return Duration(microseconds: math.max(us, 1000));
  }

  /// Wait until [bytes] may pass, then spend the tokens.
  /// Oversize requests (> burst) pass once the bucket is full
  /// and go into debt, so they can never deadlock.
  Future<void> acquire(int bytes) async {
    if (bytes <= 0) return;
    while (true) {
      final wait = waitFor(bytes);
      if (wait == Duration.zero) {
        _tokens -= bytes;
        return;
      }
      await _sleep(wait);
    }
  }
}

/// Thrown by [paced] when the caller's shouldContinue turns
/// false (e.g. cache-while-play after a track switch).
class PacingAborted implements Exception {
  const PacingAborted();
  @override
  String toString() => 'pacing aborted';
}

/// Re-emit [source] in [paceSliceBytes] slices, each gated by
/// [pacer]. The consumer pausing (flush back-pressure, file
/// write) pauses this generator, which pauses [source] — so
/// pacing delivery also paces the upstream pull.
Stream<List<int>> paced(
  Stream<List<int>> source,
  TokenBucketPacer pacer, {
  bool Function()? shouldContinue,
}) async* {
  await for (final chunk in source) {
    var offset = 0;
    while (offset < chunk.length) {
      if (shouldContinue != null && !shouldContinue()) {
        throw const PacingAborted();
      }
      final end = math.min(offset + paceSliceBytes, chunk.length);
      await pacer.acquire(end - offset);
      if (shouldContinue != null && !shouldContinue()) {
        throw const PacingAborted();
      }
      yield chunk.sublist(offset, end);
      offset = end;
    }
  }
}

/// Hosts known to throttle / 403 aggressive pulls. Same set the
/// header proxy exists for; keep the two in sync.
bool isThrottlingProneHost(String host) =>
    host.contains('googlevideo.com') ||
    host.contains('bilivideo.') ||
    host.contains('akamaized.net');

const _kbps = 1000;

/// Estimated audio bitrate (bits/s): total/duration when both
/// are known, clamped so bad metadata cannot inflate the pace
/// (a wrong-short duration must not license a fast pull) or
/// starve playback (a wrong-long one). Unknown size/duration
/// assumes a typical 128kbps podcast/YouTube audio stream.
int estimatedBitrateBps({int? totalBytes, int? durationSec}) {
  if (totalBytes == null ||
      totalBytes <= 0 ||
      durationSec == null ||
      durationSec <= 0) {
    return 128 * _kbps;
  }
  final bps = totalBytes * 8 ~/ durationSec;
  return bps.clamp(32 * _kbps, 512 * _kbps);
}

double _speedFactor(double speed) => speed.isFinite && speed > 0 ? speed : 1.0;

/// Playback pull pace (bytes/s): ~2x estimated bitrate, scaled
/// by playback speed so 2-3x listening is not starved by a cap
/// sized for 1x. At 1x the sustained pace stays inside
/// 256-512kbps: the floor keeps low-bitrate streams buffering
/// comfortably ahead, the cap keeps even a 320kbps stream's
/// pull at ~1.6x playback instead of line speed.
int playbackPaceBytesPerSecond({
  int? totalBytes,
  int? durationSec,
  double speed = 1.0,
}) {
  final s = _speedFactor(speed);
  final est = estimatedBitrateBps(
    totalBytes: totalBytes,
    durationSec: durationSec,
  );
  final bps = (2 * est * s).clamp(256 * _kbps, 512 * _kbps * math.max(1.0, s));
  return (bps / 8).round();
}

/// Cache-while-play pace (bytes/s): at most the playback rate
/// itself (1x estimated bitrate, speed-scaled), always slower
/// than the 2x playback pull it runs beside.
int cacheWhilePlayPaceBytesPerSecond({
  int? totalBytes,
  int? durationSec,
  double speed = 1.0,
}) {
  final est = estimatedBitrateBps(
    totalBytes: totalBytes,
    durationSec: durationSec,
  );
  return (est * _speedFactor(speed) / 8).round();
}

/// Explicit user cache download pace (bytes/s): faster than
/// playback, still capped. Throttling-prone CDNs get the strict
/// cap (4x estimated, 512kbps-2Mbps); ordinary podcast CDNs,
/// which do not punish downloads, get a generous but finite
/// cap (16x estimated, 2-8Mbps) instead of line speed.
int explicitCachePaceBytesPerSecond({
  int? totalBytes,
  int? durationSec,
  required String host,
}) {
  final est = estimatedBitrateBps(
    totalBytes: totalBytes,
    durationSec: durationSec,
  );
  final bps = isThrottlingProneHost(host)
      ? (4 * est).clamp(512 * _kbps, 2 * 1000 * _kbps)
      : (16 * est).clamp(2 * 1000 * _kbps, 8 * 1000 * _kbps);
  return (bps / 8).round();
}

/// Burst allowances: playback gets 1MiB (metadata + first
/// seconds of audio instantly, also after a seek), explicit
/// cache 512KiB, background cache-while-play only 64KiB so it
/// never jumps ahead of the playback pull at track start.
const playbackBurstBytes = 1024 * 1024;
const explicitCacheBurstBytes = 512 * 1024;
const cacheWhilePlayBurstBytes = 64 * 1024;
