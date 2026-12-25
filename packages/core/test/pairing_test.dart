import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  final pairing = Pairing(
    hosts: ['192.168.1.4', '10.0.0.2'],
    port: 4455,
    stationId: 'st',
    secret: Pairing.newSecret(),
    profileId: 'pet',
  );

  test('survives the QR code', () {
    final back = Pairing.parse(pairing.encode());
    expect(back.hosts, pairing.hosts);
    expect(back.port, pairing.port);
    expect(back.stationId, 'st');
    expect(back.secret, pairing.secret);
    expect(back.profileId, 'pet');
  });

  test('refuses codes that are not ours or are damaged', () {
    final code = pairing.encode();
    for (final bad in [
      '',
      'https://example.com',
      'lullacast://pair',
      code.replaceFirst('p=4455', 'p=99999'),
      code.replaceFirst(RegExp('k=[^&]+'), 'k=c2hvcnQ='),
      code.replaceFirst(RegExp('h=[^&]+'), 'h='),
    ]) {
      expect(() => Pairing.parse(bad), throwsFormatException, reason: bad);
    }
  });

  test('a newer code asks for an update', () {
    expect(
      () => Pairing.parse(pairing.encode().replaceFirst('v=1', 'v=2')),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Update'),
        ),
      ),
    );
  });
}
