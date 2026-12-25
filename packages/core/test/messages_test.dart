import 'dart:convert';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  test('every message survives a round trip', () {
    const messages = <LinkMessage>[
      Hello(name: 'Pixel'),
      Rejected(Rejected.full),
      SessionDescription(kind: 'offer', sdp: 'v=0\r\n'),
      IceCandidate(candidate: 'candidate:1', mid: '0', line: 0),
      IceCandidate(candidate: 'candidate:2'),
      VideoRequest(on: true),
      SwitchCamera(),
      StationStatus(micHearing: true, videoOn: false, frontCamera: true),
      Goodbye(),
    ];
    for (final m in messages) {
      final back = LinkMessage.decode(m.encode());
      expect(back.runtimeType, m.runtimeType);
      expect(back.toBody(), m.toBody());
    }
  });

  test('a message from a newer app is ignored, not fatal', () {
    final m = LinkMessage.decode(
      jsonEncode({
        't': 'hologram',
        'b': {'x': 1},
      }),
    );
    expect(m, isA<UnknownMessage>());
  });

  test('extra fields from a newer app do not break a known message', () {
    final m = LinkMessage.decode(
      jsonEncode({
        't': 'video',
        'b': {'on': true, 'quality': 'hd'},
      }),
    );
    expect((m as VideoRequest).on, isTrue);
  });

  test('text that is not a message is refused', () {
    for (final bad in ['', '[]', '{"t":1,"b":{}}', '{"t":"video"}']) {
      expect(() => LinkMessage.decode(bad), throwsFormatException, reason: bad);
    }
  });
}
