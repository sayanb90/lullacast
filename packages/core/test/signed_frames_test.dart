import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  final secret = Pairing.newSecret();
  SignedFrames side(LinkRole role, {List<int>? key, String session = 's'}) =>
      SignedFrames(secret: key ?? secret, session: session, role: role);

  test('genuine frames open in order', () {
    final station = side(LinkRole.station);
    final caregiver = side(LinkRole.caregiver);
    expect(caregiver.open(station.seal('one')), 'one');
    expect(caregiver.open(station.seal('two')), 'two');
    expect(station.open(caregiver.seal('three')), 'three');
  });

  test('refuses tampering, replay, reordering, reflection, and strangers', () {
    final station = side(LinkRole.station);
    final first = station.seal('fingerprint AA');
    final second = station.seal('later');

    void refused(SignedFrames by, String frame, String why) =>
        expect(() => by.open(frame), throwsFormatException, reason: why);

    refused(
      side(LinkRole.caregiver),
      first.replaceFirst('AA', 'BB'),
      'tampered',
    );
    refused(side(LinkRole.caregiver), second, 'out of order');
    refused(side(LinkRole.station), first, 'reflected to its sender');
    refused(side(LinkRole.caregiver, session: 'other'), first, 'other session');
    refused(
      side(LinkRole.caregiver, key: Pairing.newSecret()),
      first,
      'wrong key',
    );
    refused(side(LinkRole.caregiver), 'junk', 'not a frame');

    refused(
      side(LinkRole.caregiver).apart('after setup'),
      first,
      'from the other path',
    );

    final caregiver = side(LinkRole.caregiver)..open(first);
    refused(caregiver, first, 'replayed');
  });
}
