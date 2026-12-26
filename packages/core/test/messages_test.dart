import 'dart:convert';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  test('every message survives a round trip', () {
    final messages = <LinkMessage>[
      Hello(name: 'Pixel'),
      Rejected(Rejected.full),
      SessionDescription(kind: 'offer', sdp: 'v=0\r\n'),
      SessionDescription(kind: 'offer', sdp: 'v=0\r\n', canChange: true),
      Signed('{"n":0}'),
      IceCandidate(candidate: 'candidate:1', mid: '0', line: 0),
      IceCandidate(candidate: 'candidate:2'),
      VideoRequest(on: true),
      SwitchCamera(),
      StationStatus(micHearing: true, videoOn: false, frontCamera: true),
      StationStatus(
        micHearing: true,
        videoOn: false,
        frontCamera: true,
        cameraReady: false,
        battery: 40,
        charging: true,
        sentAt: DateTime.fromMillisecondsSinceEpoch(1767225600000),
      ),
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

  test('a status from the first version still reads', () {
    final m = LinkMessage.decode(
      '{"t":"status","b":{"mic":true,"video":false,"front":true}}',
    );
    final status = m as StationStatus;
    expect(status.cameraReady, isTrue);
    expect(status.battery, isNull);
    expect(status.sentAt, isNull);
    expect(status.batteryRunningOut, isFalse);
  });

  test('warns only about a low battery that is not charging', () {
    bool warns(int? battery, bool? charging) => StationStatus(
      micHearing: true,
      videoOn: false,
      frontCamera: false,
      battery: battery,
      charging: charging,
    ).batteryRunningOut;
    expect(warns(20, false), isTrue);
    expect(warns(21, false), isFalse);
    expect(warns(5, true), isFalse);
    expect(warns(null, false), isFalse);
    expect(warns(5, null), isFalse);
  });

  test('text that is not a message is refused', () {
    for (final bad in ['', '[]', '{"t":1,"b":{}}', '{"t":"video"}']) {
      expect(() => LinkMessage.decode(bad), throwsFormatException, reason: bad);
    }
  });
}
