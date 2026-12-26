import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lullacast_core/lullacast_core.dart';

/// One WebRTC connection to the other phone, shared by both roles.
///
/// The [LinkChannel] is needed only to set the connection up. After that,
/// messages use a data channel, so losing the setup channel (later, our
/// server) does not interrupt monitoring.
class Peer {
  Peer._(this.pc, this._channel, Stream<LinkMessage> incoming) {
    pc.onIceCandidate = (c) {
      final candidate = c.candidate;
      if (candidate == null || candidate.isEmpty) return;
      _channel.send(
        IceCandidate(
          candidate: candidate,
          mid: c.sdpMid,
          line: c.sdpMLineIndex,
        ),
      );
    };
    pc.onConnectionState = (state) {
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _connected = true;
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          close();
        default:
      }
    };
    _incoming = incoming.listen(
      _onSetupMessage,
      onDone: () {
        if (!_connected) close();
      },
    );
    _setupTimer = Timer(const Duration(seconds: 20), () {
      if (!_connected) close();
    });
  }

  /// Same Wi-Fi needs no address-discovery servers, so none are contacted.
  static Future<Peer> create(
    LinkChannel channel,
    Stream<LinkMessage> incoming,
  ) async => Peer._(
    await createPeerConnection({'iceServers': <Object>[]}),
    channel,
    incoming,
  );

  final RTCPeerConnection pc;
  final LinkChannel _channel;
  late final StreamSubscription<LinkMessage> _incoming;
  late final Timer _setupTimer;
  RTCDataChannel? _data;
  Completer<void>? _answered;
  bool _connected = false;
  bool _haveRemote = false;
  final _early = <RTCIceCandidate>[];
  final _closed = Completer<void>();
  Future<void> _work = Future.value();

  /// Called on the Caregiver, before it answers, to set up its own audio.
  Future<void> Function()? beforeAnswer;
  void Function()? onReady;
  void Function(LinkMessage message)? onMessage;

  /// Whether the other phone's app knows [renegotiate].
  bool canChange = false;

  Future<void> get closed => _closed.future;
  bool get isClosed => _closed.isCompleted;

  /// Called on the Station once its tracks are in place.
  Future<void> offer() async {
    _useData(await pc.createDataChannel('link', RTCDataChannelInit()));
    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    _channel.send(
      SessionDescription(kind: 'offer', sdp: offer.sdp!, canChange: true),
    );
  }

  /// Agrees what changed on this side with the other phone, over the finished
  /// connection. Only the Caregiver does this, so two proposals never cross.
  ///
  /// Without an answer the connection is closed, because the two phones may
  /// no longer agree on what it carries.
  Future<void> renegotiate() async {
    final answered = _answered = Completer<void>();
    _work = _work
        .then((_) async {
          if (isClosed) return;
          final offer = await pc.createOffer();
          await pc.setLocalDescription(offer);
          _sendSigned(SessionDescription(kind: 'offer', sdp: offer.sdp!));
        })
        .catchError(_setupFailed);
    await Future.any([answered.future, closed])
        .timeout(const Duration(seconds: 5), onTimeout: () => close());
    if (isClosed) throw StateError('The connection closed.');
  }

  void _sendSigned(LinkMessage message) =>
      send(Signed(_channel.afterSetup.seal(message.encode())));

  void acceptData() => pc.onDataChannel = _useData;

  void send(LinkMessage message) {
    final data = _data;
    if (data?.state == RTCDataChannelState.RTCDataChannelOpen) {
      unawaited(
        data!
            .send(RTCDataChannelMessage(message.encode()))
            .catchError((Object _) {}),
      );
    }
  }

  void _useData(RTCDataChannel data) {
    _data = data;
    data.onMessage = (m) {
      if (m.isBinary) return;
      try {
        final message = LinkMessage.decode(m.text);
        if (message is Signed) {
          final body = _channel.afterSetup.open(message.frame);
          _onSetupMessage(LinkMessage.decode(body));
        } else {
          onMessage?.call(message);
        }
      } on FormatException catch (e) {
        debugPrint('Ignored a message: ${e.message}');
      }
    };
    void onState(RTCDataChannelState? state) {
      if (state == RTCDataChannelState.RTCDataChannelOpen) onReady?.call();
      if (state == RTCDataChannelState.RTCDataChannelClosed) close();
    }

    data.onDataChannelState = onState;
    if (data.state == RTCDataChannelState.RTCDataChannelOpen) {
      onState(data.state);
    }
  }

  /// Setup steps are asynchronous but must run one at a time, in order.
  void _onSetupMessage(LinkMessage message) {
    _work = _work.then((_) => _apply(message)).catchError(_setupFailed);
  }

  void _setupFailed(Object e) {
    debugPrint('Connection setup failed: $e');
    close();
  }

  Future<void> _apply(LinkMessage message) async {
    if (isClosed) return;
    switch (message) {
      case SessionDescription(:final kind, :final sdp):
        final change = _haveRemote;
        if (!change) canChange = message.canChange;
        await pc.setRemoteDescription(RTCSessionDescription(sdp, kind));
        _haveRemote = true;
        for (final c in _early) {
          await pc.addCandidate(c);
        }
        _early.clear();
        if (kind == 'offer') {
          if (!change) await beforeAnswer?.call();
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          final reply = SessionDescription(kind: 'answer', sdp: answer.sdp!);
          change ? _sendSigned(reply) : _channel.send(reply);
        } else {
          _answered?.complete();
          _answered = null;
        }
      case IceCandidate(:final candidate, :final mid, :final line):
        final c = RTCIceCandidate(candidate, mid, line);
        _haveRemote ? await pc.addCandidate(c) : _early.add(c);
      default:
        onMessage?.call(message);
    }
  }

  /// This connection's running total for [field] in its [type] audio stats.
  Future<double?> audioStat(String type, String field) =>
      stat('audio', type, field);

  Future<double?> stat(String kind, String type, String field) async {
    if (isClosed) return null;
    try {
      for (final report in await pc.getStats()) {
        if (report.type == type && report.values['kind'] == kind) {
          final value = report.values[field];
          if (value is num) return value.toDouble();
        }
      }
    } catch (e) {
      debugPrint('No stats: $e');
    }
    return null;
  }

  Future<void> close() async {
    if (isClosed) return;
    _closed.complete();
    _setupTimer.cancel();
    await _incoming.cancel();
    await _channel.close();
    await pc.dispose();
  }
}
