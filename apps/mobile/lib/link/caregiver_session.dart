import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lullacast_core/lullacast_core.dart';

import 'night_logs.dart';
import 'peer.dart';

/// The phone with the parent or owner. Keeps reconnecting until told to stop,
/// and never mistakes a broken link for a quiet room.
class CaregiverSession extends ChangeNotifier {
  CaregiverSession(this.pairing, {required this.name}) {
    _run();
    unawaited(_openLog());
    _ticker = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
  }

  final Pairing pairing;
  final String name;
  final _watchdog = LinkWatchdog();

  /// Also looks for the Station when the router has given it a new address.
  late final _finder = StationFinder(pairing, name: name);
  NightLog? _log;
  late final Timer _ticker;
  Peer? _peer;
  RTCRtpSender? _voice;
  MediaStream? _microphone;
  bool _stopped = false;

  LinkHealth health = LinkHealth.connecting;
  StationStatus? status;
  MediaStream? remote;
  bool wantsVideo = false;
  bool talking = false;

  /// The Station already has its maximum number of Caregivers.
  bool full = false;

  /// The Station was stopped on purpose.
  bool ended = false;

  Future<void> _run() async {
    while (!_stopped) {
      try {
        await _connectOnce();
      } catch (e) {
        debugPrint('Not connected: $e');
      }
      if (_stopped) return;
      status = null;
      _notify();
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _connectOnce() async {
    final channel = await _finder.connect();
    if (_stopped) return channel.close();
    final peer = _peer = await Peer.create(channel, channel.messages);
    peer.acceptData();
    peer.pc.onTrack = (event) {
      if (event.streams.isEmpty) return;
      remote = event.streams.first;
      _notify();
    };
    peer.beforeAnswer = () async {
      // Reserve a slot for talking, but leave this phone's microphone alone
      // until the button is held.
      for (final t in await peer.pc.getTransceivers()) {
        if (t.receiver.track?.kind == 'audio') {
          await t.setDirection(TransceiverDirection.SendRecv);
          _voice = t.sender;
        }
      }
    };
    peer.onReady = () {
      full = false;
      if (wantsVideo) _askForVideo();
      if (!kIsWeb && defaultTargetPlatform != TargetPlatform.linux) {
        unawaited(Helper.setSpeakerphoneOn(true));
      }
    };
    peer.onMessage = _onMessage;
    await peer.closed;
    _peer = null;
    _voice = null;
    remote = null;
  }

  void _onMessage(LinkMessage message) {
    switch (message) {
      case StationStatus():
        status = message;
        _watchdog.heartbeat(micHearing: message.micHearing);
        if (message.sentAt case final at?) _log?.stationClock(at);
        _tick();
      case Rejected():
        full = true;
      case Goodbye():
        ended = true;
        unawaited(stop());
      default:
    }
    _notify();
  }

  Future<void> _tick() async {
    final packets = await _peer?.audioStat('inbound-rtp', 'packetsReceived');
    if (_stopped) return;
    if (packets != null) _watchdog.audioPackets(packets.toInt());
    _log?.alive();
    if (_watchdog.health != health) {
      health = _watchdog.health;
      _log?.link(health);
      _notify();
    }
  }

  Future<void> _openLog() async {
    final log = await NightLogs.open(LinkRole.caregiver);
    if (_stopped) return log?.stop();
    _log = log?..link(health);
  }

  /// Call when this phone has really started or stopped ringing.
  void logAlarm({required bool ringing}) => _log?.alarm(ringing: ringing);

  void showVideo(bool on) {
    wantsVideo = on;
    _log?.video(on: on);
    _askForVideo();
    _notify();
  }

  /// False while nobody can see this phone's screen.
  set watching(bool value) {
    if (_watching == value) return;
    _watching = value;
    if (wantsVideo) _askForVideo();
  }

  bool _watching = true;

  void _askForVideo() => _peer?.send(VideoRequest(on: wantsVideo && _watching));

  /// Seconds of sound this phone has actually played, not only received.
  Future<double> get playedSeconds async =>
      await _peer?.audioStat('inbound-rtp', 'totalSamplesDuration') ?? 0;

  /// How many pictures have been shown on this connection.
  Future<int> get videoFrames async =>
      (await _peer?.stat('video', 'inbound-rtp', 'framesDecoded'))?.toInt() ??
      0;

  void switchCamera() => _peer?.send(const SwitchCamera());

  /// Throws if this phone's microphone is refused.
  Future<void> talk(bool on) async {
    talking = on;
    _notify();
    try {
      if (on) {
        _microphone ??= await navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': false,
        });
      }
    } catch (_) {
      talking = false;
      _notify();
      rethrow;
    }
    // The button may have been released while permission was being asked.
    final track = talking ? _microphone?.getAudioTracks().first : null;
    await _voice?.replaceTrack(track);
    _log?.talk(on: track != null && _voice != null);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _finder.stop();
    _ticker.cancel();
    _log?.stop();
    await _peer?.close();
    for (final track in _microphone?.getTracks() ?? <MediaStreamTrack>[]) {
      await track.stop();
    }
    await _microphone?.dispose();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
