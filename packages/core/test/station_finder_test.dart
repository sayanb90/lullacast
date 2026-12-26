import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_core/src/finder_packets.dart';
import 'package:test/test.dart';

import 'sweep_plan_test.dart' show OnNetwork;

/// Uses 127.77.0.0/24, where every address reaches this computer.
/// Waits for something that will happen, however busy the machine is, or if
/// another program briefly held the Station's port.
Future<void> eventually(bool Function() done) async {
  final waited = Stopwatch()..start();
  while (!done() && waited.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  const old = '127.77.0.4';
  const moved = '127.77.0.9';
  const stranger = '127.77.0.6';
  final secret = Pairing.newSecret();
  late int finderPort;

  Future<LanStation> stationAt(String host, {Uint8List? otherSecret}) async {
    final station = await LanStation.start(
      secret: otherSecret ?? secret,
      address: InternetAddress(host),
      finderPort: finderPort,
    );
    addTearDown(station.close);
    return station;
  }

  Pairing pairedWith(int port) => Pairing(
    hosts: [old],
    port: port,
    stationId: 'st',
    secret: secret,
    profileId: 'baby',
  );

  StationFinder finderFor(Pairing pairing) {
    final finder = StationFinder(
      pairing,
      name: 'Pixel',
      finderPort: finderPort,
      timeout: const Duration(seconds: 1),
      localAddresses: () async => [OnNetwork('127.77.0.2', 24)],
    );
    addTearDown(finder.stop);
    return finder;
  }

  /// Something else on the network that listens for probes.
  Future<List<Datagram>> eavesdropAt(
    String host, {
    void Function(RawDatagramSocket socket, Datagram probe)? answer,
  }) async {
    final socket = await RawDatagramSocket.bind(host, finderPort);
    addTearDown(socket.close);
    final heard = <Datagram>[];
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket.receive();
      if (datagram == null) return;
      heard.add(datagram);
      answer?.call(socket, datagram);
    });
    return heard;
  }

  /// A link server that is not a Station. Returns everything it was told.
  Future<(int, List<Object?>)> fakeLinkAt(String host, String nonce) async {
    final server = await HttpServer.bind(host, 0);
    addTearDown(() => server.close(force: true));
    final told = <Object?>[];
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      addTearDown(socket.close);
      socket.add(nonce);
      socket.listen(told.add);
    });
    return (server.port, told);
  }

  setUp(() async {
    final free = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    finderPort = free.port;
    free.close();
  });

  test('finds a Station that moved to another address and port', () async {
    final first = await stationAt(old);
    final finder = finderFor(pairedWith(first.port));
    final link = await finder.connect();
    expect((await first.caregivers.first).name, 'Pixel');
    final lost = link.messages.isEmpty;
    await first.close();
    await lost;

    final second = await stationAt(moved);
    expect(second.port, isNot(first.port));
    final again = await finder.connect();
    final caregiver = await second.caregivers.first;
    expect(caregiver.name, 'Pixel');
    caregiver.channel.send(const Goodbye());
    expect(await again.messages.first, isA<Goodbye>());
  });

  test('connects to a Station that has not moved, once', () async {
    final station = await stationAt(old);
    final names = <String>[];
    station.caregivers.listen((c) => names.add(c.name));
    await finderFor(pairedWith(station.port)).connect();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(names, ['Pixel']);
  });

  test('stops asking once the link is back', () async {
    final heard = await eavesdropAt('127.77.0.250');
    final known = await eavesdropAt(old);
    await stationAt(moved);
    await finderFor(pairedWith(1)).connect();
    final asked = known.length;
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(known, hasLength(asked));
    expect(heard, isEmpty, reason: 'the sweep ended before this address');
  });

  test('stop ends the search', () async {
    final finder = finderFor(pairedWith(1));
    final result = expectLater(
      finder.connect(),
      throwsA(isA<SocketException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 700));
    finder.stop();
    await result.timeout(const Duration(milliseconds: 200));
    await expectLater(finder.connect(), throwsA(isA<SocketException>()));
  });

  test('a missing Station fails in bounded time, then rests', () async {
    final heard = await eavesdropAt('127.77.0.250');
    final finder = finderFor(pairedWith(1));
    final clock = Stopwatch()..start();
    await expectLater(finder.connect(), throwsA(isA<SocketException>()));
    expect(clock.elapsed, lessThan(const Duration(seconds: 12)));
    expect(clock.elapsed, greaterThan(const Duration(seconds: 4)));
    expect(heard, hasLength(1));
    await expectLater(finder.connect(), throwsA(isA<SocketException>()));
    expect(heard, hasLength(1), reason: 'the next pass is not due');
  });

  test('a probe tells a listener nothing about the family', () async {
    final heard = await eavesdropAt(old);
    final finder = finderFor(pairedWith(1));
    unawaited(finder.connect().then((_) {}, onError: (_) {}));
    await eventually(() => heard.isNotEmpty);
    finder.stop();
    final other = finderFor(pairedWith(1));
    unawaited(other.connect().then((_) {}, onError: (_) {}));
    await eventually(() => heard.length > 1);
    other.stop();

    final [first, second] = [for (final d in heard) d.data];
    expect(first, hasLength(49));
    final text = latin1.decode(first);
    expect(text, isNot(contains('Pixel')));
    expect(text, isNot(contains(latin1.decode(secret))));
    // Only the version number is the same in two searches.
    expect(first[0], second[0]);
    expect(first.sublist(1, 17), isNot(second.sublist(1, 17)));
    expect(first.sublist(17), isNot(second.sublist(17)));
  });

  test('the Station is silent to everybody but its Caregivers', () async {
    final station = await stationAt(old);
    final socket = await RawDatagramSocket.bind('127.77.0.2', 0);
    addTearDown(socket.close);
    final answers = <Datagram>[];
    socket.listen((_) {
      if (socket.receive() case final answer?) answers.add(answer);
    });
    void ask(List<int> bytes) =>
        socket.send(bytes, InternetAddress(old), finderPort);
    final genuine = Probe(secret);
    ask([]);
    ask([1, 2, 3]);
    ask(Uint8List(49));
    ask(Probe(Pairing.newSecret()).bytes);
    ask([...genuine.bytes, 0]);
    ask([2, ...genuine.bytes.skip(1)]);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(answers, isEmpty);
    ask(genuine.bytes);
    await eventually(() => answers.isNotEmpty);
    expect(answers, hasLength(1), reason: 'listening: ${station.canBeFound}');
    expect(genuine.portFrom(answers.single.data), station.port);
    expect(answers.single.data.length, lessThan(genuine.bytes.length));
    expect(Probe(secret).portFrom(answers.single.data), isNull);
  });

  group('a stranger', () {
    test('that makes up or repeats answers is ignored', () async {
      final (port, told) = await fakeLinkAt(stranger, 'nonce');
      final wrong = Pairing.newSecret();
      final stale = answerProbe(secret, Probe(secret).bytes, port)!;
      await eavesdropAt(
        stranger,
        answer: (socket, probe) {
          final forged = answerProbe(wrong, Probe(wrong).bytes, port)!;
          for (final bytes in [forged, stale, probe.data, Uint8List(35)]) {
            socket.send(bytes, probe.address, probe.port);
          }
        },
      );
      final station = await stationAt(moved);
      await finderFor(pairedWith(1)).connect();
      expect((await station.caregivers.first).name, 'Pixel');
      expect(told, isEmpty);
    });

    test('that passes on a genuine answer is not told anything', () async {
      // It asks the Station with the Caregiver's own probe, so the answer is
      // genuine, but comes from the stranger's address.
      final station = await stationAt('127.77.0.30');
      late RawDatagramSocket relay;
      relay = await RawDatagramSocket.bind(stranger, finderPort);
      addTearDown(relay.close);
      Datagram? asker;
      var passedOn = 0;
      relay.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = relay.receive()!;
        if (d.address.address == '127.77.0.30') {
          passedOn++;
          relay.send(d.data, asker!.address, asker!.port);
        } else {
          asker = d;
          relay.send(d.data, InternetAddress('127.77.0.30'), finderPort);
        }
      });
      final told = <Object?>[];
      var visits = 0;
      final fake = await HttpServer.bind(stranger, station.port);
      addTearDown(() => fake.close(force: true));
      fake.listen((request) async {
        visits++;
        final socket = await WebSocketTransformer.upgrade(request);
        addTearDown(socket.close);
        socket.add(provenNonce(Pairing.newSecret(), 'x'));
        socket.listen(told.add);
      });
      await finderFor(pairedWith(1)).connect();
      expect((await station.caregivers.first).name, 'Pixel');
      expect(passedOn, greaterThan(0));
      expect(visits, greaterThan(0), reason: 'or this tests nothing');
      expect(told, isEmpty);
    });

    test('that took the old address cannot hold up the search', () async {
      final (port, _) = await fakeLinkAt(old, 'nonce');
      final station = await stationAt(moved);
      final clock = Stopwatch()..start();
      await finderFor(pairedWith(port)).connect();
      expect((await station.caregivers.first).name, 'Pixel');
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('that took the old address is told nothing, once the Station has '
        'proved itself', () async {
      final first = await stationAt(old);
      final finder = finderFor(pairedWith(first.port));
      await finder.connect();
      await first.close();
      final fake = await HttpServer.bind(old, first.port);
      addTearDown(() => fake.close(force: true));
      final told = <Object?>[];
      var visits = 0;
      fake.listen((request) async {
        visits++;
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add('nonce');
        socket.listen(told.add);
      });
      await expectLater(finder.connect(), throwsA(isA<SocketException>()));
      expect(visits, 1);
      expect(told, isEmpty);
    });
  });

  group('older apps', () {
    test('an older Station is still reached', () async {
      final server = await HttpServer.bind(old, 0);
      addTearDown(() => server.close(force: true));
      final hello = Completer<LinkMessage>();
      server.listen((request) async {
        final theirs = request.uri.queryParameters['n'];
        final socket = await WebSocketTransformer.upgrade(request);
        addTearDown(socket.close);
        socket.add('plain');
        final frames = SignedFrames(
          secret: secret,
          session: 'plain|$theirs',
          role: LinkRole.station,
        );
        socket.listen((frame) {
          hello.complete(LinkMessage.decode(frames.open(frame as String)));
          for (final kind in ['offer', 'second']) {
            socket.add(
              frames.seal(SessionDescription(kind: kind, sdp: 'x').encode()),
            );
          }
        });
      });
      final link = await finderFor(pairedWith(server.port)).connect();
      expect((await hello.future as Hello).name, 'Pixel');
      final heard = await link.messages.take(2).toList();
      expect(
        [for (final m in heard) (m as SessionDescription).kind],
        ['offer', 'second'],
        reason: 'the message that proved it is not lost',
      );
    });

    test('an older Caregiver still connects to this Station', () async {
      // It takes the Station's whole first message as the random number.
      final station = await stationAt(old);
      final socket = await WebSocket.connect(
        'ws://$old:${station.port}/link?n=mine',
      );
      addTearDown(socket.close);
      final nonce = await socket.first;
      expect(isProvenNonce(secret, 'mine', nonce as String), isTrue);
      final link = await connectOverLan(pairedWith(station.port), name: 'Old');
      addTearDown(link.close);
      expect((await station.caregivers.first).name, 'Old');
    });
  });

  test('a taken finder port does not stop the Station', () async {
    await eavesdropAt(old);
    final station = await stationAt(old);
    expect(station.canBeFound, isFalse);
    await finderFor(pairedWith(station.port)).connect();
    expect((await station.caregivers.first).name, 'Pixel');
  });

  test('a refused send does not end the socket for good', () async {
    final heard = await eavesdropAt(old);
    final udp = UdpPort(InternetAddress.anyIPv4, 0, (_, _) {});
    addTearDown(udp.close);
    // Broadcast needs a special permission, so the system refuses it.
    final refused = InternetAddress('255.255.255.255');
    for (var i = 0; i < 3; i++) {
      expect(await udp.send([i], refused, finderPort), isTrue);
      while (!await udp.send([i], InternetAddress(old), finderPort)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect([for (final d in heard) d.data.single], [0, 1, 2]);
    expect({for (final d in heard) d.port}, hasLength(1), reason: 'same port');
  });
}
