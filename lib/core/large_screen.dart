import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Large-screen (Android TV / car head unit) mode.
///
/// Detection: Android UiModeManager reports TELEVISION / CAR on real
/// TVs and Android Automotive, but many domestic TV boxes and car
/// screens sideload apps as plain phones — so Settings also offers a
/// manual on/off override. Width alone is NOT used for auto: the
/// tablet layout already adapts well and must not change.
class LargeScreen {
  static const _channel = MethodChannel('earstash/device');

  /// True when Android itself says TV or car. Updated once at start.
  static final ValueNotifier<bool> detected = ValueNotifier(false);

  static Future<void> detect() async {
    try {
      final v = await _channel.invokeMethod<String>('formFactor');
      detected.value = v == 'tv' || v == 'car';
    } catch (_) {
      // Non-Android / channel missing: manual override still works.
    }
  }

  /// mode: auto | on | off (persisted in Store).
  static bool resolve(String mode, bool detectedTvOrCar) =>
      switch (mode) {
        'on' => true,
        'off' => false,
        _ => detectedTvOrCar,
      };
}
