import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lullacast/link/caregiver_session.dart';
import 'package:lullacast/link/night_logs.dart';
import 'package:lullacast/link/station_session.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';

/// Runs a Station and a Caregiver inside one app on a real Android system,
/// while tool/android_background_test.sh presses the buttons from outside: it
/// turns the screen off, swipes the app away, and silences the microphone.
///
/// Run it with that script, not on its own.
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

  /// Asks the script to do something, then gives it time to act.
  Future<void> outside(String action, {int seconds = 15}) async {
    debugPrint('LULLACAST_DO $action');
    await Future<void>.delayed(Duration(seconds: seconds));
  }

  testWidgets('the Station keeps listening without its screen', (tester) async {
    await tester.runAsync(() async {
      final station = StationSession(babyProfile);
      await station.start();
      expect(station.background, isTrue, reason: 'the service started');

      final caregiver = CaregiverSession(
        Pairing.parse(station.pairing!.encode()),
        name: 'Test',
      );
      await until(() => caregiver.health == LinkHealth.live, 'live');
      expect(caregiver.status!.battery, isNotNull);

      Future<void> stillWorks(String when) async {
        // Longer than the watchdog allows, so stale audio cannot pass.
        for (var i = 0; i < 35; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          expect(caregiver.health, isNot(LinkHealth.lost), reason: when);
        }
        expect(caregiver.health, LinkHealth.live, reason: when);
        caregiver.showVideo(true);
        await until(
          () => caregiver.status?.videoOn ?? false,
          'camera opens $when',
        );
        final before = await caregiver.videoFrames;
        await Future<void>.delayed(const Duration(seconds: 5));
        expect(
          await caregiver.videoFrames,
          greaterThan(before),
          reason: 'pictures arrive $when',
        );
        caregiver.showVideo(false);
        await until(() => !caregiver.status!.videoOn, 'camera closes $when');
        debugPrint('LULLACAST_OK $when');
      }

      // First prove the checks below can fail: Android cuts the microphone
      // off, as it would without the service, and only silence is left.
      // Long enough that only new sound can make it look recent.
      await Future<void>.delayed(const Duration(seconds: 6));
      final working = (await station.readMicrophone())!;
      debugPrint('LULLACAST_OK mic: $working');
      expect(
        working.sinceSound,
        lessThan(const Duration(seconds: 2)),
        reason: 'this device needs a working microphone in a noisy room',
      );
      await outside('mute-microphone', seconds: 1);
      final muted = Stopwatch()..start();
      while (caregiver.health != LinkHealth.lost) {
        if (muted.elapsed.inSeconds > 40) {
          fail('Timed out: no alarm for a silenced microphone');
        }
        await Future<void>.delayed(const Duration(seconds: 4));
        debugPrint('LULLACAST_OK mic: ${await station.readMicrophone()}');
      }
      expect(caregiver.status!.micHearing, isFalse);
      debugPrint(
        'LULLACAST_OK alarm ${muted.elapsed.inSeconds}s after Android '
        'silenced the microphone',
      );
      await outside('unmute-microphone', seconds: 1);
      await until(() => caregiver.health == LinkHealth.live, 'hears again');
      debugPrint('LULLACAST_OK recovery when it returns');

      await stillWorks('on screen');
      await outside('screen-off');
      await stillWorks('with the screen off');
      await outside('swipe-away');
      await stillWorks('with the app swiped away');

      await caregiver.stop();
      await station.stop();
      await outside('check-stopped');

      // Both sessions ran here, so there is a log from each side.
      final folder = (await NightLogs.latest)!.parent;
      for (final role in LinkRole.values) {
        final log = folder.listSync().whereType<File>().firstWhere(
          (f) => f.uri.pathSegments.last.startsWith(role.name),
        );
        final record = NightRecord.parse(log.readAsBytesSync());
        expect(record.problems, isEmpty, reason: role.name);
        expect(record.last!.event, NightEvent.stop, reason: role.name);
        final events = {for (final e in record.entries) e.event};
        expect(events, contains(NightEvent.video), reason: role.name);
        expect(
          events,
          contains(
            role == LinkRole.station ? NightEvent.mic : NightEvent.clock,
          ),
        );
        debugPrint(
          'LULLACAST_OK ${role.name} log: ${record.entries.length} lines',
        );
      }
      debugPrint('LULLACAST_DONE');
    });
  }, timeout: const Timeout(Duration(minutes: 12)));
}
