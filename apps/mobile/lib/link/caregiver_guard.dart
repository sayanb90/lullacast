import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

import 'background.dart';
import 'caregiver_session.dart';

/// Makes sure this phone never goes quiet without saying so, on screen or
/// locked.
///
/// It rings and shows why when the Station can no longer be heard, keeps the
/// ongoing notification truthful, and leaves a message with the phone's system
/// in case the app itself is stopped.
class CaregiverGuard with WidgetsBindingObserver, ChangeNotifier {
  CaregiverGuard(this._session, this._profile);

  static const _renewEvery = Duration(seconds: 20);
  static const _stoppedAfter = Duration(seconds: 90);

  final CaregiverSession _session;
  final SubjectProfile _profile;
  final _policy = AlarmPolicy();
  final _alarm = AudioPlayer();
  final _keepAwake = AudioPlayer();
  Timer? _renewal;
  bool _sounding = false;
  AlarmReason? _shownReason;
  bool _shownEnded = false;
  String? _shownStatus;
  bool _disposed = false;

  /// Whether monitoring carries on with the screen off.
  bool background = false;
  bool get ringing => _policy.ringing;
  AlarmReason? get reason => _policy.reason;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    Background.listen(onSilence: silence, onRenew: _renew);
    _session.addListener(_update);
    try {
      await _alarm.setAudioContext(_loud);
      await _alarm.setReleaseMode(ReleaseMode.loop);
      // Loaded now, so that ringing later needs no files and no waiting.
      await _alarm.setSource(AssetSource('alarm.wav'));
      if (_isIPhone) {
        // iOS freezes an app within seconds of its sound stopping, which is
        // exactly when the link has died and the alarm is needed.
        await _keepAwake.setAudioContext(_loud);
        await _keepAwake.setReleaseMode(ReleaseMode.loop);
        await _keepAwake.play(AssetSource('silence.wav'));
      }
    } catch (e) {
      debugPrint('Alarm sound setup: $e');
    }
    if (_disposed) return;
    background = await Background.startCaregiver(_status);
    if (_disposed) return unawaited(Background.stop());
    _renewal = Timer.periodic(_renewEvery, (_) => _renew());
    _renew();
    _update();
  }

  static bool get _isIPhone => defaultTargetPlatform == TargetPlatform.iOS;

  /// Plays as an alarm, so Android's silent mode does not mute it, and
  /// alongside the Station's sound rather than instead of it.
  static final _loud = AudioContext(
    android: const AudioContextAndroid(
      isSpeakerphoneOn: true,
      audioMode: AndroidAudioMode.inCommunication,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.alarm,
      audioFocus: AndroidAudioFocus.none,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playAndRecord,
      options: const {
        AVAudioSessionOptions.defaultToSpeaker,
        AVAudioSessionOptions.mixWithOthers,
        AVAudioSessionOptions.allowBluetooth,
      },
    ),
  );

  String get _status => switch (_session.health) {
    LinkHealth.connecting => 'Connecting',
    LinkHealth.live => 'Listening to your ${_profile.subject}',
    LinkHealth.unsteady => 'The connection is unsteady',
    LinkHealth.lost => 'Not hearing your ${_profile.subject}',
  };

  void _update() {
    if (_disposed) return;
    _policy.update(
      health: _session.health,
      micDead: _session.status?.micHearing == false,
      ended: _session.ended,
    );
    _sound(_policy.ringing);
    _show();
    notifyListeners();
  }

  void silence() {
    _policy.silence();
    _sound(false);
    _show();
    if (!_disposed) notifyListeners();
  }

  void _sound(bool on) {
    if (on == _sounding) return;
    _sounding = on;
    unawaited(
      (on ? _alarm.resume() : _alarm.stop())
          .then((_) => _session.logAlarm(ringing: on))
          .catchError((Object e) => debugPrint('Alarm sound: $e')),
    );
  }

  void _show() {
    if (_session.ended) {
      if (_shownEnded) return;
      _shownEnded = true;
      _finish();
      unawaited(
        Background.alert(
          'Monitoring has ended',
          'The other phone stopped listening.',
        ),
      );
      return;
    }
    if (_status != _shownStatus) {
      _shownStatus = _status;
      unawaited(Background.update(_status));
    }
    final reason = _policy.reason;
    if (reason == _shownReason) return;
    _shownReason = reason;
    unawaited(
      reason == null
          ? Background.clearAlert()
          : Background.alert(
              _profile.lostMessage,
              explain(reason),
              silence: 'Silence',
            ),
    );
  }

  static String explain(AlarmReason reason) => switch (reason) {
    AlarmReason.connection => 'The connection to the other phone was lost.',
    AlarmReason.microphone => 'The other phone\'s microphone has stopped.',
  };

  void _renew() {
    if (_disposed || _session.ended) return;
    unawaited(
      Background.renewStoppedNotice(
        'Lullacast has stopped',
        'This phone can no longer hear your ${_profile.subject}, or warn you. '
            'Open Lullacast to carry on.',
        within: _stoppedAfter,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nobody sees the picture, so spare both phones the work.
    _session.watching = state == AppLifecycleState.resumed;
  }

  /// Monitoring is over on purpose: leave nothing behind that says otherwise.
  void _finish() {
    _renewal?.cancel();
    _sound(false);
    unawaited(_keepAwake.stop().catchError((_) {}));
    unawaited(Background.forgetStoppedNotice());
    unawaited(Background.stop());
  }

  @override
  void dispose() {
    if (_disposed) return;
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_update);
    Background.listen();
    _finish();
    if (!_shownEnded) unawaited(Background.clearAlert());
    _disposed = true;
    unawaited(_alarm.dispose());
    unawaited(_keepAwake.dispose());
    super.dispose();
  }
}
