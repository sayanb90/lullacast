import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  late LanStation station;
  late Pairing pairing;
  late StreamIterator<CaregiverConnection> arrivals;

  Future<CaregiverConnection> nextCaregiver() async {
    await arrivals.moveNext();
    return arrivals.current;
  }

  Pairing pair({Uint8List? secret, List<String> hosts = const ['127.0.0.1']}) =>
      Pairing(
        hosts: hosts,
        port: station.port,
        stationId: 'st',
        secret: secret ?? pairing.secret,
        profileId: 'baby',
      );

  setUp(() async {
    final secret = Pairing.newSecret();
    station = await LanStation.start(secret: secret);
    arrivals = StreamIterator(station.caregivers);
    pairing = Pairing(
      hosts: ['127.0.0.1'],
      port: station.port,
      stationId: 'st',
      secret: secret,
      profileId: 'baby',
    );
  });
  tearDown(() => station.close());

  test('messages travel both ways', () async {
    final channel = await connectOverLan(pairing, name: 'Pixel');
    final caregiver = await nextCaregiver();
    expect(caregiver.name, 'Pixel');

    caregiver.channel.send(const SessionDescription(kind: 'offer', sdp: 'x'));
    expect(await channel.messages.first, isA<SessionDescription>());
  });

  test('both can still sign for each other after setup', () async {
    final channel = await connectOverLan(pairing, name: 'Pixel');
    final caregiver = await nextCaregiver();
    final here = channel.afterSetup, there = caregiver.channel.afterSetup;
    await channel.close();
    expect(there.open(here.seal('offer')), 'offer');
    expect(here.open(there.seal('answer')), 'answer');
  });

  test('the Station sees messages sent after the hello', () async {
    final channel = await connectOverLan(pairing, name: 'Pixel');
    channel.send(const SessionDescription(kind: 'answer', sdp: 'y'));
    final caregiver = await nextCaregiver();
    expect(await caregiver.messages.first, isA<SessionDescription>());
  });

  test('each side notices when the other leaves', () async {
    final channel = await connectOverLan(pairing, name: 'Pixel');
    final caregiver = await nextCaregiver();
    final left = caregiver.messages.isEmpty;
    await channel.close();
    expect(await left, isTrue);

    final second = await connectOverLan(pairing, name: 'Pixel');
    final gone = second.messages.isEmpty;
    await station.close();
    expect(await gone, isTrue);
  });

  test('a phone without the secret never becomes a Caregiver', () async {
    final stranger = await connectOverLan(
      pair(secret: Pairing.newSecret()),
      name: 'Stranger',
    );
    expect(await stranger.messages.isEmpty, isTrue, reason: 'cut off');
    await connectOverLan(pairing, name: 'Pixel');
    expect((await nextCaregiver()).name, 'Pixel', reason: 'first one in');
  });

  test('stray web requests do not disturb the Station', () async {
    final client = HttpClient();
    final request = await client.get('127.0.0.1', station.port, '/');
    expect((await request.close()).statusCode, HttpStatus.notFound);
    client.close();
    await connectOverLan(pairing, name: 'Pixel');
    expect((await nextCaregiver()).name, 'Pixel');
  });

  test('tries each address until one answers', () async {
    // 192.0.2.1 is reserved for documentation, so nothing answers there.
    final channel = await connectOverLan(
      pair(hosts: ['192.0.2.1', '127.0.0.1']),
      name: 'Pixel',
      timeout: const Duration(milliseconds: 500),
    );
    expect((await nextCaregiver()).name, 'Pixel');
    await channel.close();
  });

  test('fails clearly when the Station is gone', () async {
    await station.close();
    expect(connectOverLan(pairing, name: 'Pixel'), throwsA(isA<Exception>()));
  });
}
