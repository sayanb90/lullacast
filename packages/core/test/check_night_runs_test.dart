import 'dart:convert';
import 'dart:io';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

// The tool lives at the repository root. Its tests are here so that
// `dart test`, and so CI, runs them.
import '../../../tool/check_night_runs.dart';

const _hour = 3600;
const _nightEnd = 8 * _hour + 600;

/// Writes the log one phone would, from events at seconds into the night.
class _Phone {
  _Phone(this.role, this.platform, {this.clockAhead = Duration.zero});

  final LinkRole role;
  final String platform;
  Duration clockAhead;

  /// The phone corrects its clock by this much, at this moment.
  Duration correction = Duration.zero;
  num correctedAt = 0;
  final events = <(num, String, Map<String, Object>)>[];

  void add(num at, String event, [Map<String, Object> values = const {}]) =>
      events.add((at, event, values));
  void on(num at, String event) => add(at, event, {'on': true});
  void off(num at, String event) => add(at, event, {'on': false});
  void link(num at, String health) => add(at, 'link', {'health': health});
  void start(num at) =>
      add(at, 'start', {'role': role.name, 'platform': platform});

  /// The app did nothing between these times.
  void silent(num from, num to) =>
      events.removeWhere((e) => e.$1 >= from && e.$1 <= to);
  void remove(String event) => events.removeWhere((e) => e.$2 == event);

  int time(num at) => DateTime.utc(2026, 1, 1, 21)
      .add(clockAhead)
      .add(at >= correctedAt ? correction : Duration.zero)
      .add(Duration(milliseconds: (at * 1000).round()))
      .millisecondsSinceEpoch;

  String write() {
    final order = [for (final (i, e) in events.indexed) (i, e)]
      ..sort((a, b) {
        final byTime = a.$2.$1.compareTo(b.$2.$1);
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    var n = 0;
    final out = StringBuffer();
    for (final (_, (at, event, values)) in order) {
      if (event == 'start') n = 0;
      out.writeln(jsonEncode({'t': time(at), 'n': n++, 'e': event, ...values}));
    }
    return out.toString();
  }
}

/// A night on which everything worked. Tests then break it.
class _Night {
  _Night(this.name, String platform)
    : station = _Phone(LinkRole.station, platform),
      caregiver = _Phone(
        LinkRole.caregiver,
        platform == 'ios' ? 'android' : 'ios',
        clockAhead: const Duration(minutes: 3),
      ) {
    station
      ..start(0)
      ..on(5, 'mic')
      ..add(5, 'battery', {'percent': 90, 'charging': true})
      ..add(5, 'heat', {'state': 'normal'})
      ..on(2 * _hour, 'playing')
      ..off(2 * _hour + 900, 'playing');
    caregiver
      ..start(20)
      ..link(20, 'connecting')
      ..link(30, 'live')
      ..on(3 * _hour, 'talk')
      ..off(3 * _hour + 5, 'talk');
    for (final at in [_hour, 5 * _hour]) {
      caregiver
        ..on(at, 'video')
        ..off(at + 60, 'video');
      station
        ..on(at + 1, 'video')
        ..off(at + 61, 'video');
    }
    clip(4 * _hour, 'cry');
    clip(4 * _hour + 120, 'whine');
    for (var at = 10; at < _nightEnd; at += 10) {
      station.add(at, 'alive');
      if (at > 30) caregiver.add(at + 3, 'alive');
    }
    station.add(_nightEnd, 'stop');
    caregiver.add(_nightEnd + 1, 'stop');
  }

  final String name;
  final _Phone station;
  final _Phone caregiver;

  void clip(num at, String sound, {bool detected = true}) {
    caregiver.add(at, 'clip', {'sound': sound});
    if (detected) station.add(at + 6, 'detection', {'sound': sound});
  }

  /// The Station's app dies. Null [alarmAfter]: the Caregiver never rings.
  void stationDies(num at, num seconds, {num? alarmAfter = 32}) {
    station
      ..silent(at, at + seconds)
      ..start(at + seconds)
      ..on(at + seconds + 1, 'mic');
    caregiver
      ..link(at + 11, 'unsteady')
      ..link(at + 32, 'lost')
      ..link(at + seconds + 5, 'live');
    if (alarmAfter != null) {
      caregiver
        ..on(at + alarmAfter, 'alarm')
        ..off(at + seconds + 5, 'alarm');
    }
  }

  void write(Directory root) {
    // The heartbeats carry the Station's clock, so none arrive while the
    // Station is dead.
    final heard = station.events.map((e) => e.$1).toSet();
    for (var at = 60; at < _nightEnd; at += 60) {
      if (heard.contains(at)) {
        caregiver.add(at + 0.1, 'clock', {'station': station.time(at)});
      }
    }
    final folder = Directory('${root.path}/$name')..createSync();
    File('${folder.path}/station.jsonl').writeAsStringSync(station.write());
    File('${folder.path}/caregiver.jsonl').writeAsStringSync(caregiver.write());
  }
}

void main() {
  late Directory root;
  late _Night android;
  late _Night iphone;

  setUp(() {
    root = Directory.systemTemp.createTempSync('night_runs');
    android = _Night('android', 'android');
    iphone = _Night('iphone', 'ios');
  });
  tearDown(() => root.deleteSync(recursive: true));

  void write() {
    android.write(root);
    iphone.write(root);
  }

  (bool, String) check() {
    final out = StringBuffer();
    return (checkNightRuns(root, out), '$out');
  }

  void passes() {
    write();
    final (ok, out) = check();
    expect(ok, isTrue, reason: out);
  }

  void failsWith(String why, {bool written = false}) {
    if (!written) write();
    final (ok, out) = check();
    expect(out, contains(why));
    expect(ok, isFalse);
  }

  group('passes', () {
    test('two good nights', passes);
    test('a dead Station that alarmed in time', () {
      android.stationDies(6 * _hour, 300);
      passes();
    });
    test('a dead microphone that alarmed in time', () {
      android.station
        ..off(6 * _hour, 'mic')
        ..on(6 * _hour + 300, 'mic');
      android.caregiver
        ..link(6 * _hour + 1, 'lost')
        ..on(6 * _hour + 1, 'alarm')
        ..link(6 * _hour + 301, 'live')
        ..off(6 * _hour + 301, 'alarm');
      passes();
    });
    test('a lost connection that alarmed in time', () {
      android.caregiver
        ..link(6 * _hour + 11, 'unsteady')
        ..link(6 * _hour + 31, 'lost')
        ..on(6 * _hour + 31, 'alarm')
        ..link(6 * _hour + 400, 'live')
        ..off(6 * _hour + 400, 'alarm');
      passes();
    });
    test('a dropout too short to need an alarm', () {
      android.stationDies(6 * _hour, 25, alarmAfter: null);
      android.caregiver.events.removeWhere(
        (e) => e.$2 == 'link' && e.$3['health'] == 'lost',
      );
      passes();
    });
    test('a Station that dies after 8 hours, with an alarm', () {
      android.station.silent(_nightEnd - 60, _nightEnd + 1);
      android.caregiver
        ..silent(_nightEnd, _nightEnd + 2)
        ..link(_nightEnd - 40, 'unsteady')
        ..link(_nightEnd - 30, 'lost')
        ..on(_nightEnd - 30, 'alarm')
        ..add(_nightEnd + 5, 'stop');
      passes();
    });
  });

  group('phones whose clocks differ', () {
    for (final minutes in [-20, -3, 0, 45]) {
      test('by $minutes minutes: the same verdicts', () {
        android.caregiver.clockAhead = Duration(minutes: minutes);
        android.stationDies(6 * _hour, 300);
        passes();
      });
      test('by $minutes minutes: a late alarm is still late', () {
        android.caregiver.clockAhead = Duration(minutes: minutes);
        android.stationDies(6 * _hour, 300, alarmAfter: 70);
        failsWith('rang only after 80 seconds');
      });
    }
    test('even if the Station corrects its clock during the night', () {
      android.station
        ..correctedAt = 5 * _hour + 200
        ..correction = const Duration(minutes: 7);
      passes();
    });
    test('even if a heartbeat arrives late', () {
      android.caregiver.add(6 * _hour + 40, 'clock', {
        'station': android.station.time(6 * _hour + 10),
      });
      android.stationDies(6 * _hour + 60, 300);
      passes();
    });
    test('cannot be compared without a clock reading', () {
      write();
      final file = File('${root.path}/android/caregiver.jsonl');
      android.caregiver.remove('clock');
      file.writeAsStringSync(android.caregiver.write());
      failsWith('never notes the Station\'s clock', written: true);
    });
  });

  group('fails for missing logs:', () {
    test('no folder', () {
      root.deleteSync();
      failsWith('no passing night with an Android', written: true);
      root.createSync();
    });
    test('no nights', () {
      failsWith('no passing night with an iPhone', written: true);
    });
    test('only an Android night', () {
      android.write(root);
      failsWith('no passing night with an iPhone', written: true);
    });
    test('only an iPhone night', () {
      iphone.write(root);
      failsWith('no passing night with an Android', written: true);
    });
    for (final (role, name) in [
      ('station', 'Station'),
      ('caregiver', 'Caregiver'),
    ]) {
      test('no $role log', () {
        write();
        File('${root.path}/android/$role.jsonl').deleteSync();
        failsWith('The $name\'s log is missing', written: true);
      });
    }
    test('a log outside a night\'s folder', () {
      write();
      File('${root.path}/station.jsonl').writeAsStringSync('');
      failsWith('not in a folder of its own night', written: true);
    });
  });

  group('fails for short nights:', () {
    test('under 8 hours', () {
      android.station
        ..silent(7 * _hour, _nightEnd + 1)
        ..add(7 * _hour, 'stop');
      android.caregiver
        ..silent(7 * _hour, _nightEnd + 2)
        ..add(7 * _hour + 1, 'stop');
      failsWith('It listened for 6 h 59 min');
    });
    test('gaps do not count, even with an alarm', () {
      android.stationDies(6 * _hour, 1800);
      failsWith('It listened for 7 h 39 min');
    });
  });

  group('fails for gaps:', () {
    test('no alarm', () {
      android.stationDies(6 * _hour, 300, alarmAfter: null);
      failsWith('alarm never rang');
    });
    test('a dead microphone without an alarm', () {
      android.station
        ..off(6 * _hour, 'mic')
        ..on(6 * _hour + 300, 'mic');
      failsWith('its microphone was not hearing) and the Caregiver\'s alarm');
    });
    test('a microphone that never worked', () {
      android.station.remove('mic');
      failsWith('its microphone was not hearing');
    });
    test('a lost connection without an alarm', () {
      android.caregiver
        ..link(6 * _hour, 'unsteady')
        ..link(6 * _hour + 400, 'live');
      failsWith('(connection lost) and the Caregiver\'s alarm never rang');
    });
    test('an alarm for an earlier gap does not count for the next', () {
      android
        ..stationDies(6 * _hour, 300)
        ..stationDies(7 * _hour, 300, alarmAfter: null);
      failsWith('6 h 59 min into the night, listening stopped');
    });
    test('a Station log that simply stops is not a quiet night', () {
      android.station.silent(_nightEnd - 120, _nightEnd + 1);
      failsWith('its log ends) and the Caregiver\'s alarm never rang');
    });
    test('a Station stopped by hand in the middle', () {
      android.station
        ..silent(6 * _hour, 6 * _hour + 300)
        ..add(6 * _hour, 'stop')
        ..start(6 * _hour + 300)
        ..on(6 * _hour + 301, 'mic');
      failsWith('stopped by hand');
    });
    test('a Caregiver app that died and came back', () {
      android.caregiver
        ..silent(6 * _hour, 6 * _hour + 300)
        ..start(6 * _hour + 300)
        ..link(6 * _hour + 305, 'live');
      failsWith('the Caregiver\'s own app was not working');
    });
    test('a Caregiver log that simply stops', () {
      android.caregiver.silent(_nightEnd - 300, _nightEnd + 2);
      failsWith('the Caregiver\'s own app was not working');
    });
  });

  group('fails for contradictory logs:', () {
    test('"Listening" shown while the Station was dead', () {
      android.stationDies(6 * _hour, 600);
      android.caregiver.link(6 * _hour + 200, 'live');
      failsWith('showed "Listening" although');
    });
    test('phones from different nights', () {
      write();
      iphone.station.clockAhead = const Duration(days: 1);
      File('${root.path}/iphone/station.jsonl')
          .writeAsStringSync(iphone.station.write());
      failsWith('different nights', written: true);
    });
    test('one log from two phones', () {
      android.station.add(_hour, 'start', {
        'role': 'station',
        'platform': 'ios',
      });
      failsWith('contradicts itself about which phone');
    });
    test('two Station logs in one night', () {
      write();
      File('${root.path}/android/station.jsonl')
          .copySync('${root.path}/android/station-2.jsonl');
      failsWith('two logs from a Station', written: true);
    });
    test('a Caregiver that never heard the Station', () {
      android.caregiver.remove('link');
      failsWith('never heard the Station');
    });
  });

  test('fails for a damaged log', () {
    write();
    final file = File('${root.path}/android/station.jsonl');
    final lines = file.readAsLinesSync()..removeAt(500);
    file.writeAsStringSync('${lines.join('\n')}\n');
    failsWith(
      'station.jsonl is damaged: lines are missing before line 501',
      written: true,
    );
  });

  group('fails for the tester\'s part:', () {
    test('a clip that was not detected', () {
      android.clip(7 * _hour, 'cry', detected: false);
      failsWith('1 of 2 played cry clips were not detected');
    });
    test('a clip detected as something else, or too late', () {
      android
        ..clip(7 * _hour, 'whine', detected: false)
        ..station.add(7 * _hour + 5, 'detection', {'sound': 'cry'})
        ..station.add(7 * _hour + 40, 'detection', {'sound': 'whine'});
      failsWith('1 of 2 played whine clips were not detected');
    });
    test('one detection does not stand for two clips', () {
      android
        ..clip(7 * _hour, 'cry')
        ..clip(7 * _hour + 3, 'cry', detected: false);
      failsWith('1 of 3 played cry clips were not detected');
    });
    test('no clips', () {
      android.caregiver.remove('clip');
      failsWith('No recorded clip was played');
    });
    test('no whine on either night', () {
      for (final night in [android, iphone]) {
        night.caregiver.events.removeWhere((e) => e.$3['sound'] == 'whine');
      }
      failsWith('No recorded whine was played');
    });
    test('video used once', () {
      android.caregiver.silent(5 * _hour, 5 * _hour + 1);
      failsWith('asked for it 1 times');
    });
    test('video asked for but not shown', () {
      android.station.remove('video');
      failsWith('camera came on 0 times');
    });
    test('no talk-back', () {
      android.caregiver.remove('talk');
      failsWith('Talk-back was never used');
    });
    test('no lullaby', () {
      android.station.remove('playing');
      failsWith('never played a lullaby');
    });
  });

  test('one bad night fails, however good the others are', () {
    _Night('android-2', 'android')
      ..stationDies(6 * _hour, 300, alarmAfter: null)
      ..write(root);
    failsWith('1 of 3 nights failed');
  });

  test('a night written by NightLog itself passes', () {
    for (final platform in NightPlatform.values) {
      var clock = DateTime.utc(2026, 1, 1, 21);
      const ahead = Duration(minutes: 4);
      final folder = Directory('${root.path}/${platform.name}');
      final station = NightLog.open(
        folder,
        role: LinkRole.station,
        platform: platform,
        now: () => clock,
      )!;
      final caregiver = NightLog.open(
        folder,
        role: LinkRole.caregiver,
        platform: platform,
        now: () => clock.add(ahead),
      )!;
      for (var beat = 0; beat <= _nightEnd ~/ 5; beat++) {
        station
          ..alive()
          ..mic(hearing: true)
          ..playing(on: beat ~/ 100 == 8)
          ..video(on: beat % 1000 == 500);
        caregiver
          ..alive()
          ..stationClock(clock)
          ..link(LinkHealth.live)
          ..talk(on: beat == 700)
          ..video(on: beat % 1000 == 500);
        if (beat == 2000) station.clip(NightSound.cry);
        if (beat == 2001) station.detection(NightSound.cry);
        if (beat == 2100) station.clip(NightSound.whine);
        if (beat == 2101) station.detection(NightSound.whine);
        clock = clock.add(const Duration(seconds: 5));
      }
      station.stop();
      caregiver.stop();
    }
    final (ok, out) = check();
    expect(ok, isTrue, reason: out);
  });

  test('the command exits 0 for good nights and not for none', () {
    ProcessResult run() => Process.runSync(Platform.resolvedExecutable, [
      'run',
      '../../tool/check_night_runs.dart',
      root.path,
    ]);
    final none = run();
    expect(none.exitCode, 1, reason: '${none.stdout}${none.stderr}');
    expect(none.stdout, contains('There is no passing night'));
    write();
    final good = run();
    expect(good.exitCode, 0, reason: '${good.stdout}${good.stderr}');
  });
}
