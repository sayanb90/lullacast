import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lullacast/link/caregiver_guard.dart';
import 'package:lullacast/link/caregiver_session.dart';
import 'package:lullacast/link/night_logs.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

import 'other_phone.dart' show codePort;

/// The Caregiver's phone, locked on a bedside table.
///
/// Run it with tool/android_caregiver_test.sh, which locks the phone, breaks
/// the Station, presses "Silence" and checks what Android shows.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> until(
    bool Function() ok,
    String what, {
    int seconds = 60,
  }) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    while (!ok()) {
      if (DateTime.now().isAfter(deadline)) fail('Timed out: $what');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<void> outside(String action, {int seconds = 20}) async {
    debugPrint('LULLACAST_DO $action');
    await Future<void>.delayed(Duration(seconds: seconds));
  }

  void ok(String what) => debugPrint('LULLACAST_OK $what');

  Future<String> askOtherPhone(String path) async {
    final client = HttpClient();
    final request = await client.get('127.0.0.1', codePort, path);
    return utf8.decodeStream(await request.close());
  }

  testWidgets('a locked Caregiver still hears, and still alarms', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final session = CaregiverSession(
        Pairing.parse(await askOtherPhone('/')),
        name: 'Test',
      );
      final guard = CaregiverGuard(session, babyProfile);
      await guard.start();
      expect(guard.background, isTrue, reason: 'the service started');
      await until(() => session.health == LinkHealth.live, 'live');

      Future<double> heardThere() async =>
          double.parse(await askOtherPhone('/heard'));
      await outside('expect-microphone-closed', seconds: 5);
      expect(await heardThere(), 0, reason: 'nobody has talked yet');
      final pressed = Stopwatch()..start();
      await session.talk(true).timeout(const Duration(seconds: 10));
      expect(session.onAir, isTrue);
      ok('talking after ${pressed.elapsedMilliseconds} ms');
      // Two apps cannot share this one microphone for long: Android silences
      // the Station, which would rightly alarm after some seconds.
      await outside('expect-microphone-open', seconds: 3);
      await session.talk(false);
      final heard = await heardThere();
      expect(heard, greaterThan(0), reason: 'the Station heard the talking');
      await outside('expect-microphone-closed', seconds: 5);
      expect(await heardThere(), heard, reason: 'nothing after letting go');
      await until(() => session.health == LinkHealth.live, 'still live');
      ok('uses its microphone only while talking');

      Future<void> stillPlays(String when) async {
        final before = await session.playedSeconds;
        for (var i = 0; i < 35; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          expect(session.health, isNot(LinkHealth.lost), reason: when);
          expect(guard.ringing, isFalse, reason: when);
        }
        expect(await session.playedSeconds - before, greaterThan(25));
        ok('sound plays $when');
      }

      await outside('lock');
      await stillPlays('while locked');
      await outside('swipe-away');
      await stillPlays('after swiping the app away');
      await outside('expect-status');

      await outside('mute-other-phone', seconds: 1);
      await until(() => guard.ringing, 'alarm for a dead microphone');
      expect(guard.reason, AlarmReason.microphone);
      await outside('expect-alarm');
      ok('alarms when the microphone dies, while locked');

      await outside('press-silence', seconds: 6);
      expect(guard.ringing, isFalse, reason: 'silenced');
      expect(guard.reason, isNotNull, reason: 'still wrong');
      await outside('expect-quiet');
      ok('goes quiet from the notification');

      await outside('unmute-other-phone', seconds: 1);
      await until(() => session.health == LinkHealth.live, 'hears again');
      await outside('expect-no-alarm');
      ok('recovers');

      final broken = Stopwatch()..start();
      await outside('stop-other-phone', seconds: 1);
      await until(() => guard.ringing, 'alarm for a lost connection');
      expect(broken.elapsed.inSeconds, lessThan(45));
      expect(guard.reason, AlarmReason.connection);
      await outside('expect-alarm');
      ok('rings again for a new failure, after ${broken.elapsed.inSeconds}s');

      guard.dispose();
      await session.stop();
      await outside('expect-nothing-left');

      final log = (await NightLogs.latest)!;
      final record = NightRecord.parse(log.readAsBytesSync());
      expect(record.problems, isEmpty);
      final rang = record.entries.where(
        (e) => e.event == NightEvent.alarm && e.on!,
      );
      expect(rang, hasLength(2), reason: 'both alarms are in the night log');
      ok('the night log has both alarms');
      debugPrint('LULLACAST_DONE');
    });
  }, timeout: const Timeout(Duration(minutes: 12)));
}
