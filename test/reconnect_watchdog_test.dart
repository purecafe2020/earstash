import 'package:earstash/core/player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 21, 8);
  bool check({
    bool playing = true,
    Duration pos = const Duration(minutes: 5),
    DateTime? lastAt,
    Duration? duration = const Duration(minutes: 30),
    bool reconnecting = false,
  }) =>
      shouldReconnect(
        playing: playing,
        buffering: true,
        position: pos,
        lastPosition: pos,
        now: now,
        lastAdvanceAt: lastAt ?? now.subtract(const Duration(seconds: 20)),
        duration: duration,
        reconnecting: reconnecting,
      );

  test('stall while playing reconnects', () => expect(check(), isTrue));
  test('recent advance does not', () {
    expect(check(lastAt: now.subtract(const Duration(seconds: 5))), isFalse);
  });
  test('paused does not', () => expect(check(playing: false), isFalse));
  test('near end does not', () {
    expect(check(pos: const Duration(minutes: 29, seconds: 59)), isFalse);
  });
  test('already reconnecting does not', () {
    expect(check(reconnecting: true), isFalse);
  });
  test('backoff caps then gives up', () {
    expect(reconnectDelay(0), const Duration(seconds: 1));
    expect(reconnectDelay(4), const Duration(seconds: 15));
    expect(reconnectDelay(5), isNull);
  });
}
