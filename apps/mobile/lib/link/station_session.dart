import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

import 'background.dart';
import 'night_logs.dart';
import 'peer.dart';

class _Caregiver {
  _Caregiver(this.name, this.peer);
  final String name;
  final Peer peer;
  RTCRtpSender? video;

  /// Per connection, because only a connected one measures the microphone.
  MicMonitor mic = MicMonitor();
  bool wantsVideo = false;
}

/// The phone beside the baby or pet. Always sends sound; opens the camera only
/// while someone is watching, to save heat, battery and Wi-Fi.
class StationSession extends ChangeNotifier {
  StationSession(this.profile);

  /// The Station uploads to each Caregiver separately.
  static const maxCaregivers = 3;
  static const _heartbeatEvery = Duration(seconds: 5);

  final SubjectProfile profile;
  final _caregivers = <_Caregiver>[];
  LanStation? _lan;
  NightLog? _log;
  MediaStream? _audio;
  MediaStream? _camera;
  bool _front = false;
  bool _cameraReady = false;
  Timer? _heartbeat;
  Future<void> _cameraWork = Future.value();
  bool _stopped = false;

  Pairing? pairing;

  /// Whether listening continues with the screen off. If not, the screen must
  /// stay on.
  bool background = false;
  bool get cameraOn => _camera != null;
  List<String> get caregiverNames => [for (final c in _caregivers) c.name];

  /// Throws if the microphone is refused: a Station that cannot hear is not a
  /// Station.
  Future<void> start() async {
    _audio = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'autoGainControl': true,
        // Noise suppression keeps speech and removes the rest. Here, crying
        // and whining are the signal.
        'noiseSuppression': false,
      },
      'video': false,
    });
    await _askForCamera();
    if (_stopped) return;
    background = await Background.startStation(profile, camera: _cameraReady);
    if (_stopped) return Background.stop();
    final secret = Pairing.newSecret();
    final lan = _lan = await LanStation.start(secret: secret);
    pairing = Pairing(
      hosts: await LanStation.localAddresses(),
      port: lan.port,
      stationId: base64Url.encode(randomBytes(9)),
      secret: secret,
      profileId: profile.id,
    );
    lan.caregivers.listen(_welcome);
    _log = await NightLogs.open(LinkRole.station);
    if (_stopped) return _log?.stop();
    _heartbeat = Timer.periodic(_heartbeatEvery, (_) => _beat());
    _notify();
  }

  /// Opens the camera for a moment while somebody is holding this phone.
  ///
  /// Otherwise the permission question would first appear at night, on a
  /// phone nobody is looking at, when a Caregiver taps "Show video".
  Future<void> _askForCamera() async {
    try {
      final camera = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {'facingMode': 'environment'},
      });
      for (final track in camera.getTracks()) {
        await track.stop();
      }
      await camera.dispose();
      _cameraReady = true;
    } catch (e) {
      debugPrint('No camera, sound only: $e');
    }
  }

  Future<void> _welcome(CaregiverConnection connection) async {
    if (_stopped || _caregivers.length >= maxCaregivers) {
      connection.channel.send(const Rejected(Rejected.full));
      await connection.channel.close();
      return;
    }
    final peer = await Peer.create(connection.channel, connection.messages);
    final caregiver = _Caregiver(connection.name, peer);
    _caregivers.add(caregiver);
    unawaited(peer.closed.then((_) => _farewell(caregiver)));
    peer.onReady = () {
      caregiver.mic = MicMonitor();
      _beat();
    };
    peer.onMessage = (m) => _onMessage(caregiver, m);
    _notify();

    try {
      final audio = _audio!;
      await peer.pc.addTransceiver(
        track: audio.getAudioTracks().first,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendRecv,
          streams: [audio],
        ),
      );
      // The video slot exists from the start, so turning the camera on later
      // needs no new negotiation.
      final video = await peer.pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendOnly,
          streams: [audio],
        ),
      );
      caregiver.video = video.sender;
      await peer.offer();
    } catch (e) {
      debugPrint('Could not offer: $e');
      await peer.close();
    }
  }

  void _farewell(_Caregiver caregiver) {
    _caregivers.remove(caregiver);
    _updateCamera();
    _notify();
  }

  void _onMessage(_Caregiver from, LinkMessage message) {
    switch (message) {
      case VideoRequest(:final on):
        from.wantsVideo = on;
        _updateCamera();
      case SwitchCamera():
        _cameraWork = _cameraWork.then((_) => _switchCamera());
      default:
    }
  }

  void _updateCamera() => _cameraWork = _cameraWork
      .then((_) => _applyCamera())
      .catchError((Object e) {
        debugPrint('Camera problem: $e');
        _beat();
      });

  Future<void> _applyCamera() async {
    final wanted =
        !_stopped && _cameraReady && _caregivers.any((c) => c.wantsVideo);
    if (wanted && _camera == null) {
      _camera = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': _front ? 'user' : 'environment',
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
          'frameRate': {'ideal': 15},
        },
      });
    }
    final track = _camera?.getVideoTracks().first;
    for (final c in _caregivers.toList()) {
      if (c.peer.isClosed) continue;
      await c.video?.replaceTrack(c.wantsVideo ? track : null);
    }
    if (!wanted && _camera != null) {
      final camera = _camera!;
      _camera = null;
      await track?.stop();
      await camera.dispose();
    }
    _log?.video(on: cameraOn);
    _beat();
    _notify();
  }

  Future<void> _switchCamera() async {
    final track = _camera?.getVideoTracks().first;
    if (track == null) return;
    try {
      _front = await Helper.switchCamera(track);
    } catch (e) {
      debugPrint('Could not switch camera: $e');
    }
    _beat();
    _notify();
  }

  /// How much of the Caregivers' own sound has arrived here.
  @visibleForTesting
  Future<double> get packetsHeard async {
    var total = 0.0;
    for (final c in _caregivers.toList()) {
      total += await c.peer.audioStat('inbound-rtp', 'packetsReceived') ?? 0;
    }
    return total;
  }

  @visibleForTesting
  Future<MicReading?> readMicrophone() async {
    final id = _audio?.getAudioTracks().firstOrNull?.id;
    return id == null ? null : Background.microphone(id);
  }

  Future<void> _beat() async {
    _log?.alive();
    if (_caregivers.isEmpty) return;
    final phone = await Background.phoneState;
    if (phone case final phone?) {
      _log?.battery(percent: phone.level, charging: phone.charging);
      _log?.heat(phone.heat);
    }
    final microphone = await readMicrophone();
    await Future.wait([
      for (final c in _caregivers.toList()) _sendStatus(c, phone, microphone),
    ]);
  }

  Future<void> _sendStatus(
    _Caregiver to,
    PhoneState? phone,
    MicReading? microphone,
  ) async {
    final energy = await to.peer.audioStat('media-source', 'totalAudioEnergy');
    if (energy != null) to.mic.energy(energy);
    final hearing = microphone?.hearing ?? to.mic.hearing;
    _log?.mic(hearing: hearing);
    to.peer.send(
      StationStatus(
        micHearing: hearing,
        videoOn: cameraOn,
        frontCamera: _front,
        cameraReady: _cameraReady,
        battery: phone?.level,
        charging: phone?.charging,
        sentAt: DateTime.now(),
      ),
    );
  }

  void _notify() {
    if (!_stopped) notifyListeners();
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _heartbeat?.cancel();
    _log?.stop();
    for (final c in _caregivers) {
      c.peer.send(const Goodbye());
    }
    // Give the goodbye a moment to leave, or every Caregiver would alarm.
    if (_caregivers.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    for (final c in _caregivers.toList()) {
      await c.peer.close();
    }
    await _lan?.close();
    await _cameraWork;
    for (final stream in [_camera, _audio].nonNulls) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      await stream.dispose();
    }
    _camera = null;
    await Background.stop();
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
