import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

/// Keeps the Station listening while its screen is off.
///
/// Only Android allows this. Elsewhere [start] answers false, and the Station
/// has to stay on screen.
abstract final class Background {
  static const _channel = MethodChannel('lullacast/station_service');
  static bool get _supported => defaultTargetPlatform == TargetPlatform.android;

  /// Call while the app is on screen and its permissions are granted.
  static Future<bool> start(
    SubjectProfile profile, {
    required bool camera,
  }) async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('start', {
            'title': 'Listening to your ${profile.subject}',
            'text': 'Open Lullacast to stop.',
            'camera': camera,
          }) ??
          false;
    } on PlatformException catch (e) {
      debugPrint('No background listening: $e');
      return false;
    }
  }

  static Future<void> stop() async {
    if (_supported) await _channel.invokeMethod<void>('stop');
  }

  /// Null where the phone cannot tell us.
  static Future<({int level, bool charging})?> get battery async {
    if (!_supported) return null;
    final reading = await _channel.invokeMapMethod<String, Object>('battery');
    if (reading case {'level': final int level, 'charging': final bool charging}
        when level >= 0 && level <= 100) {
      return (level: level, charging: charging);
    }
    return null;
  }

  /// Whether the phone may still cut the app off to save battery.
  static Future<bool> get batteryRestricted async =>
      _supported &&
      (await _channel.invokeMethod<bool>('batteryRestricted') ?? false);

  static Future<void> openBatterySettings() =>
      _channel.invokeMethod<void>('openBatterySettings');
}
