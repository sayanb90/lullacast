import 'dart:convert';

import 'package:crypto/crypto.dart';

enum LinkRole { station, caregiver }

/// Signs and checks every connection-setup message with the pairing secret.
///
/// WebRTC encrypts the media with keys whose fingerprints travel in these
/// messages. Signing them is what stops anything in the middle, including our
/// own server later on, from swapping in its own keys and listening.
///
/// Each signature covers the sender's role, this connection's [session] and a
/// counter, so a frame cannot be reflected, reordered or replayed.
class SignedFrames {
  SignedFrames({
    required List<int> secret,
    required this.session,
    required this.role,
  }) : _hmac = Hmac(sha256, secret);

  SignedFrames._(this._hmac, this.session, this.role);

  /// For another path between the same two phones. A frame from one path is
  /// refused on the other.
  SignedFrames apart(String path) =>
      SignedFrames._(_hmac, '$session|$path', role);

  final Hmac _hmac;
  final String session;
  final LinkRole role;
  int _sent = 0;
  int _received = 0;

  String seal(String body) {
    final n = _sent++;
    return jsonEncode({'n': n, 'm': '${_mac(role, n, body)}', 'b': body});
  }

  /// Throws a [FormatException] if the frame is not the next genuine one.
  String open(String frame) {
    final json = jsonDecode(frame);
    if (json case {
      'n': final int n,
      'm': final String mac,
      'b': final String body,
    }) {
      final sender = role == LinkRole.station
          ? LinkRole.caregiver
          : LinkRole.station;
      if (n != _received || !_sameText(mac, '${_mac(sender, n, body)}')) {
        throw const FormatException('Message failed its signature check.');
      }
      _received++;
      return body;
    }
    throw const FormatException('Malformed frame.');
  }

  Digest _mac(LinkRole sender, int n, String body) =>
      _hmac.convert(utf8.encode(jsonEncode([sender.name, session, n, body])));

  static bool _sameText(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
