import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

typedef PhoneState = ({int level, bool charging, HeatState heat});

/// What the phone's own system does for us while the screen is off.
///
/// Android: `MonitorService.kt` and `Notices.kt`. iPhone: `AppDelegate.swift`.
abstract final class Background {
  static const _channel = MethodChannel('lullacast/background');
  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static bool get _phone =>
      _android || defaultTargetPlatform == TargetPlatform.iOS;

  /// Lets the Station keep its microphone and camera with the screen off.
  /// Answers false where that is impossible, as on an iPhone: the Station then
  /// has to stay on screen.
  ///
  /// Call while the app is on screen and its permissions are granted.
  static Future<bool> startStation(
    SubjectProfile profile, {
    required bool camera,
  }) => _start('station', 'Listening to your ${profile.subject}', camera);

  /// Lets a Caregiver keep playing sound with the screen off.
  static Future<bool> startCaregiver(String title) =>
      _start('caregiver', title, false);

  static Future<bool> _start(String role, String title, bool camera) async {
    if (!_phone) return false;
    try {
      return await _channel.invokeMethod<bool>('start', {
            'role': role,
            'title': title,
            'text': _howToStop,
            'camera': camera,
          }) ??
          false;
    } on PlatformException catch (e) {
      debugPrint('Not working in the background: $e');
      return false;
    }
  }

  static const _howToStop = 'Open Lullacast to stop.';

  /// Changes what the ongoing notification says.
  static Future<void> update(String title) =>
      _call('update', {'title': title, 'text': _howToStop});

  static Future<void> stop() => _call('stop');

  /// Shows a notification, with a button named [silence] if given.
  static Future<void> alert(String title, String text, {String? silence}) =>
      _call('alert', {'title': title, 'text': text, 'silence': silence});

  static Future<void> clearAlert() => _call('clearAlert');

  /// Leaves a message with the phone, to be shown if this is not called again
  /// within [within]. It covers the one thing the app cannot report itself:
  /// having been stopped.
  static Future<void> renewStoppedNotice(
    String title,
    String text, {
    required Duration within,
  }) => _call('renew', {
    'title': title,
    'text': text,
    'seconds': within.inSeconds,
  });

  static Future<void> forgetStoppedNotice() => _call('forget');

  /// [onSilence]: the button on the alert was pressed. [onRenew]: the phone
  /// needs [renewStoppedNotice] again now.
  static void listen({VoidCallback? onSilence, VoidCallback? onRenew}) =>
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'silence') onSilence?.call();
        if (call.method == 'renewNow') onRenew?.call();
      });

  /// From 0 to 1, or null where the phone cannot tell us.
  static Future<double?> get alarmVolume async =>
      _phone ? await _channel.invokeMethod<double>('alarmVolume') : null;

  /// Null where the phone cannot tell us.
  static Future<PhoneState?> get phoneState async {
    if (!_android) return null;
    final reading = await _channel.invokeMapMethod<String, Object>('battery');
    if (reading
        case {
          'level': final int level,
          'charging': final bool charging,
          'heat': final int heat,
        }
        when level >= 0 && level <= 100) {
      return (
        level: level,
        charging: charging,
        // Android counts from 0, no heat, to 6, about to shut down.
        heat: switch (heat) {
          0 => HeatState.normal,
          1 || 2 => HeatState.warm,
          3 => HeatState.hot,
          _ => HeatState.critical,
        },
      );
    }
    return null;
  }

  /// What the microphone behind this WebRTC track really delivers, or null
  /// where the phone cannot tell us.
  static Future<MicReading?> microphone(String trackId) async {
    if (!_android) return null;
    final reading = await _channel.invokeMapMethod<String, Object>(
      'microphone',
      {'track': trackId},
    );
    if (reading case {
      'sinceBuffer': final int buffer,
      'sinceSound': final int sound,
      'silenced': final bool silenced,
    }) {
      return MicReading(
        sinceBuffer: Duration(milliseconds: buffer),
        sinceSound: Duration(milliseconds: sound),
        silenced: silenced,
      );
    }
    return null;
  }

  /// Whether the phone may still cut the app off to save battery.
  static Future<bool> get batteryRestricted async =>
      _android &&
      (await _channel.invokeMethod<bool>('batteryRestricted') ?? false);

  static Future<void> openBatterySettings() => _call('openBatterySettings');

  static Future<void> _call(String method, [Object? arguments]) async {
    if (_phone) await _channel.invokeMethod<void>(method, arguments);
  }
}
