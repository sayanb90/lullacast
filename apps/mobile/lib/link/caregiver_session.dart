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

  /// The slot this phone's voice travels in. It only listens until the button
  /// is held, because an open slot also opens this phone's microphone.
  RTCRtpTransceiver? _voice;
  Future<void> _voiceWork = Future.value();
  MediaStream? _microphone;
  bool _stopped = false;

  LinkHealth health = LinkHealth.connecting;
  StationStatus? status;
  MediaStream? remote;
  bool wantsVideo = false;

  /// The button is held.
  bool talking = false;

  /// The Station can hear this phone.
  bool onAir = false;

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
      for (final t in await peer.pc.getTransceivers()) {
        if (t.receiver.track?.kind == 'audio') {
          _voice = t;
          // An older Station cannot open the slot later.
          if (!peer.canChange) {
            await t.setDirection(TransceiverDirection.SendRecv);
          }
        }
      }
    };
    peer.onReady = () {
      full = false;
      if (wantsVideo) _askForVideo();
      if (talking) talk(true).ignore();
      if (!kIsWeb && defaultTargetPlatform != TargetPlatform.linux) {
        unawaited(Helper.setSpeakerphoneOn(true));
      }
    };
    peer.onMessage = _onMessage;
    await peer.closed;
    _peer = null;
    _voice = null;
    remote = null;
    _setOnAir(false);
    await _closeMicrophone();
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
  Future<void> talk(bool on) {
    talking = on;
    _notify();
    // One at a time, because the button can be pressed faster than this works.
    final work = _voiceWork.then((_) => _applyVoice());
    _voiceWork = work.catchError((Object _) {});
    return work;
  }

  Future<void> _applyVoice() async {
    final peer = _peer;
    final voice = _voice;
    if (_stopped || peer == null || voice == null || talking == onAir) return;
    if (talking) {
      try {
        _microphone ??= await navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': false,
        });
      } catch (_) {
        talking = false;
        _notify();
        rethrow;
      }
    }
    try {
      // The button may be released at any point, also while permission is
      // being asked.
      if (talking) await _openSlot(peer, voice, TransceiverDirection.SendRecv);
      if (talking) await _speak(peer, voice.sender);
      if (!talking) {
        await voice.sender.replaceTrack(null);
        _setOnAir(false);
        await _openSlot(peer, voice, TransceiverDirection.RecvOnly);
      }
    } catch (e) {
      debugPrint('Could not change who is heard: $e');
    }
    if (!onAir) await _closeMicrophone();
  }

  /// Says that the Station can hear only once sound is really leaving. A phone
  /// can take a while to start its microphone, and the first word would be lost.
  Future<void> _speak(Peer peer, RTCRtpSender sender) async {
    Future<double> sent() async =>
        await peer.audioStat('outbound-rtp', 'packetsSent') ?? 0;
    final before = await sent();
    await sender.replaceTrack(_microphone?.getAudioTracks().first);
    while (talking && !peer.isClosed) {
      if (await sent() > before) return _setOnAir(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  void _setOnAir(bool value) {
    if (onAir == value) return;
    onAir = value;
    _log?.talk(on: value);
    _notify();
  }

  Future<void> _openSlot(
    Peer peer,
    RTCRtpTransceiver voice,
    TransceiverDirection direction,
  ) async {
    if (!peer.canChange) return;
    await voice.setDirection(direction);
    await peer.renegotiate();
  }

  Future<void> _closeMicrophone() async {
    final microphone = _microphone;
    _microphone = null;
    for (final track in microphone?.getTracks() ?? <MediaStreamTrack>[]) {
      await track.stop();
    }
    await microphone?.dispose();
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
    await _closeMicrophone();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
