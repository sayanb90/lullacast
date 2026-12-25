import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  late DateTime clock;
  DateTime now() => clock;
  void wait(int seconds) => clock = clock.add(Duration(seconds: seconds));

  setUp(() => clock = DateTime.utc(2026));

  group('LinkWatchdog', () {
    test('goes live, then unsteady, then lost', () {
      final dog = LinkWatchdog(now: now);
      expect(dog.health, LinkHealth.connecting);
      dog
        ..heartbeat(micHearing: true)
        ..audioPackets(50);
      expect(dog.health, LinkHealth.live);
      wait(10);
      expect(dog.health, LinkHealth.unsteady);
      wait(20);
      expect(dog.health, LinkHealth.lost);
    });

    /// Runs a minute of 5-second ticks after the link is live.
    LinkHealth afterAMinute({
      required bool heartbeat,
      required bool mic,
      required bool audio,
    }) {
      final dog = LinkWatchdog(now: now);
      var packets = 50;
      dog
        ..heartbeat(micHearing: true)
        ..audioPackets(packets);
      for (var i = 0; i < 12; i++) {
        wait(5);
        if (heartbeat) dog.heartbeat(micHearing: mic);
        dog.audioPackets(audio ? packets += 250 : packets);
      }
      return dog.health;
    }

    test('stays live only while everything is arriving', () {
      expect(
        afterAMinute(heartbeat: true, mic: true, audio: true),
        LinkHealth.live,
      );
    });
    test('heartbeats without audio are not a sleeping baby', () {
      expect(
        afterAMinute(heartbeat: true, mic: true, audio: false),
        LinkHealth.lost,
      );
    });
    test('audio without heartbeats is not a sleeping baby', () {
      expect(
        afterAMinute(heartbeat: false, mic: true, audio: true),
        LinkHealth.lost,
      );
    });
    test('a dead microphone is not a sleeping baby', () {
      expect(
        afterAMinute(heartbeat: true, mic: false, audio: true),
        LinkHealth.lost,
      );
    });

    test('a dead microphone alarms at once and clears when it returns', () {
      final dog = LinkWatchdog(now: now)
        ..heartbeat(micHearing: true)
        ..audioPackets(50)
        ..heartbeat(micHearing: false);
      expect(dog.health, LinkHealth.lost);
      dog.heartbeat(micHearing: true);
      expect(dog.health, LinkHealth.live);
    });

    test('never connecting is also a loss', () {
      final dog = LinkWatchdog(now: now);
      wait(30);
      expect(dog.health, LinkHealth.lost);
    });

    test('recovers after a reconnect restarts the packet count', () {
      final dog = LinkWatchdog(now: now)
        ..heartbeat(micHearing: true)
        ..audioPackets(9000);
      wait(40);
      expect(dog.health, LinkHealth.lost);
      dog
        ..heartbeat(micHearing: true)
        ..audioPackets(3);
      expect(dog.health, LinkHealth.live);
    });
  });

  test('MicMonitor notices energy that stops growing', () {
    final mic = MicMonitor(now: now)..energy(0.1);
    wait(9);
    expect(mic.hearing, isTrue);
    mic.energy(0.1000001);
    wait(9);
    expect(mic.hearing, isTrue);
    mic.energy(0.1000001);
    wait(1);
    expect(mic.hearing, isFalse);
    mic.energy(0.2);
    expect(mic.hearing, isTrue);
  });

  group('MicReading', () {
    bool hears({int buffer = 0, int sound = 0, bool silenced = false}) =>
        MicReading(
          sinceBuffer: Duration(seconds: buffer),
          sinceSound: Duration(seconds: sound),
          silenced: silenced,
        ).hearing;

    test('a working microphone in a room', () => expect(hears(), isTrue));
    test('silenced by the system is noticed quickly', () {
      expect(hears(sound: 4, silenced: true), isTrue);
      expect(hears(sound: 5, silenced: true), isFalse);
    });
    test('another app being silenced does not matter', () {
      expect(hears(silenced: true), isTrue);
    });
    test('a very quiet room gets the benefit of the doubt, for a while', () {
      expect(hears(sound: 59), isTrue);
      expect(hears(sound: 60), isFalse);
    });
    test('a recording that stops is dead', () {
      expect(hears(buffer: 10), isFalse);
    });
  });
}
