import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'pairing.dart';
import 'signed_frames.dart';

/// Where every Station listens for a Caregiver that has lost it. Fixed, so
/// that a Caregiver needs only an address to try. IANA has not assigned it, and
/// it is below the ports phones hand out by themselves.
const defaultFinderPort = 24735;

const _version = 1;
const _nonceLength = 16;
const _macLength = 32;

/// Every value signed here starts with "lullacast", which no [SignedFrames]
/// signature does, so neither kind can be passed off as the other.
List<int> _mac(List<int> secret, String kind, List<Object> values) => Hmac(
  sha256,
  secret,
).convert(utf8.encode(jsonEncode(['lullacast', kind, ...values]))).bytes;

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// "Is my Station here?" Holds a random number and a signature, and nothing
/// that stays the same from one search to the next.
class Probe {
  Probe(this._secret) : _nonce = randomBytes(_nonceLength);

  final List<int> _secret;
  final Uint8List _nonce;

  late final Uint8List bytes = Uint8List.fromList([
    _version,
    ..._nonce,
    ..._mac(_secret, 'probe', _nonce),
  ]);

  /// The Station's port, or null unless [answer] is a genuine answer to this
  /// very probe.
  int? portFrom(Uint8List answer) {
    if (answer.length != 3 + _macLength || answer[0] != _version) return null;
    final port = answer[1] << 8 | answer[2];
    final genuine = _same(
      Uint8List.sublistView(answer, 3),
      _mac(_secret, 'answer', [..._nonce, port]),
    );
    return genuine && port > 0 ? port : null;
  }
}

/// The Station's answer, or null if [probe] is not from one of its Caregivers.
/// Shorter than the probe, so it cannot be used to amplify an attack.
Uint8List? answerProbe(List<int> secret, Uint8List probe, int port) {
  if (probe.length != 1 + _nonceLength + _macLength || probe[0] != _version) {
    return null;
  }
  final nonce = Uint8List.sublistView(probe, 1, 1 + _nonceLength);
  final mac = Uint8List.sublistView(probe, 1 + _nonceLength);
  if (!_same(mac, _mac(secret, 'probe', nonce))) return null;
  return Uint8List.fromList([
    _version,
    port >> 8,
    port & 0xff,
    ..._mac(secret, 'answer', [...nonce, port]),
  ]);
}

/// The Station's random number for a new link, with proof that it holds the
/// pairing secret. An older Caregiver uses the whole text as the random number
/// and never looks inside.
String provenNonce(List<int> secret, String caregiverNonce) {
  final random = base64Url.encode(randomBytes(_nonceLength));
  return '$random.${_proof(secret, random, caregiverNonce)}';
}

bool isProvenNonce(
  List<int> secret,
  String caregiverNonce,
  String stationNonce,
) {
  final dot = stationNonce.indexOf('.');
  return dot > 0 &&
      _same(
        utf8.encode(stationNonce.substring(dot + 1)),
        utf8.encode(
          _proof(secret, stationNonce.substring(0, dot), caregiverNonce),
        ),
      );
}

String _proof(List<int> secret, String random, String caregiverNonce) =>
    base64Url.encode(_mac(secret, 'link', [random, caregiverNonce]));

/// A UDP socket that comes back on the same port after an error.
///
/// Dart closes the whole socket when one send fails, for example because the
/// Wi-Fi was away for a moment.
class UdpPort {
  UdpPort(this._address, this._port, this._onDatagram);

  final InternetAddress _address;
  int _port;
  final void Function(UdpPort self, Datagram datagram) _onDatagram;
  RawDatagramSocket? _socket;
  Timer? _reopen;
  bool _closed = false;

  bool get isOpen => _socket != null;

  /// Tries again by itself, now and then, if the port cannot be had.
  Future<void> open() async {
    _reopen?.cancel();
    if (_closed || _socket != null) return;
    try {
      // On Linux, sharing the port would let another app take the packets.
      final socket = await RawDatagramSocket.bind(
        _address,
        _port,
        reuseAddress: false,
      );
      if (_closed || _socket != null) {
        socket.close();
        return;
      }
      _port = socket.port;
      _socket = socket;
      // Otherwise the end of every send wakes the app up.
      socket.writeEventsEnabled = false;
      socket.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final datagram = socket.receive();
          if (datagram != null) _onDatagram(this, datagram);
        },
        onError: (_) => _lost(socket),
        onDone: () => _lost(socket),
      );
    } on Exception {
      _retryIn(const Duration(seconds: 5));
    }
  }

  void _lost(RawDatagramSocket socket) {
    if (_socket != socket) return;
    _socket = null;
    _retryIn(const Duration(milliseconds: 50));
  }

  void _retryIn(Duration delay) {
    if (!_closed) _reopen = Timer(delay, open);
  }

  /// False if the packet should be sent again later. An address the system
  /// refuses counts as sent: trying again would not help.
  Future<bool> send(List<int> bytes, InternetAddress to, int port) async {
    if (_socket == null) await open();
    final socket = _socket;
    if (socket == null) return false;
    if (socket.send(bytes, to, port) > 0) return true;
    // Dart reports a refusal a moment later, by closing the socket. If it is
    // still open, the system's queue was only full.
    await Future<void>.delayed(Duration.zero);
    return _socket != socket;
  }

  void close() {
    _closed = true;
    _reopen?.cancel();
    final socket = _socket;
    _socket = null;
    socket?.close();
  }
}
