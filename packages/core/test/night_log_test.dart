import 'dart:convert';
import 'dart:io';

import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory folder;
  late DateTime clock;
  void wait(Duration time) => clock = clock.add(time);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('night_log');
    clock = DateTime.utc(2026, 1, 1, 21);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  NightLog open([LinkRole role = LinkRole.station]) => NightLog.open(
    folder,
    role: role,
    platform: NightPlatform.android,
    now: () => clock,
  )!;
  List<File> files() => folder.listSync().cast<File>();
  NightRecord read() => NightRecord.parse(files().single.readAsBytesSync());

  void writeEverything(NightLog log) => log
    ..link(LinkHealth.live)
    ..mic(hearing: true)
    ..alarm(ringing: true)
    ..detection(NightSound.whine)
    ..clip(NightSound.cry)
    ..video(on: true)
    ..talk(on: true)
    ..playing(on: true)
    ..battery(percent: 80, charging: true)
    ..heat(HeatState.warm)
    ..stationClock(clock);

  test('every kind of event is written with its time and read back', () {
    final log = open();
    writeEverything(log);
    wait(const Duration(seconds: 10));
    log
      ..alive()
      ..stop();
    final record = read();
    expect(record.problems, isEmpty);
    expect(record.entries.map((e) => e.event).toSet(), {...NightEvent.values});
    expect(record.entries.first.at, DateTime.utc(2026, 1, 1, 21));
    expect(record.last!.at, clock);
  });

  test('holds only numbers, yes or no, and known words', () {
    final log = open();
    writeEverything(log);
    log.stop();
    final words = {
      for (final values in <List<Enum>>[
        NightEvent.values,
        NightPlatform.values,
        NightSound.values,
        HeatState.values,
        LinkHealth.values,
        LinkRole.values,
      ])
        for (final value in values) value.name,
    };
    for (final line in files().single.readAsLinesSync()) {
      for (final value in (jsonDecode(line) as Map).values) {
        expect(value, anyOf(isA<int>(), isA<bool>(), isIn(words)));
      }
    }
  });

  test('writes only changes', () {
    final log = open();
    for (var i = 0; i < 5; i++) {
      log
        ..mic(hearing: true)
        ..battery(percent: 80, charging: true);
    }
    log.mic(hearing: false);
    expect(read().entries, hasLength(4));
  });

  for (final cut in [1, 10, 30]) {
    test('survives a kill that cuts $cut characters off a line', () {
      open().mic(hearing: true);
      final file = files().single;
      final bytes = file.readAsBytesSync();
      file.writeAsBytesSync(bytes.sublist(0, bytes.length - cut));
      expect(read().problems, isEmpty);

      wait(const Duration(minutes: 1));
      open().mic(hearing: true);
      final record = read();
      expect(record.problems, isEmpty);
      expect(
        record.entries.where((e) => e.event == NightEvent.start),
        hasLength(2),
      );
      expect(record.last!.event, NightEvent.mic);
    });
  }

  test('a new night, or a night after a deliberate stop, is a new file', () {
    open();
    open(LinkRole.caregiver);
    expect(files(), hasLength(2));
    wait(const Duration(hours: 11));
    open().stop();
    expect(files(), hasLength(2));
    wait(const Duration(seconds: 1));
    open();
    expect(files(), hasLength(3));
    wait(const Duration(hours: 13));
    open();
    expect(files(), hasLength(4));
  });

  test('a phone that cannot write gets no log instead of an error', () {
    final blocked = File('${folder.path}/file')..createSync();
    expect(
      NightLog.open(
        Directory(blocked.path),
        role: LinkRole.station,
        platform: NightPlatform.ios,
      ),
      isNull,
    );
  });

  test('stays small over 10 hours', () {
    final log = open();
    for (var i = 0; i < 10 * 3600 / 5; i++) {
      log
        ..mic(hearing: true)
        ..battery(percent: 100 - i ~/ 72, charging: false)
        ..stationClock(clock)
        ..alive();
      if (i % 12 == 0) log.detection(NightSound.movement);
      wait(const Duration(seconds: 5));
    }
    log.stop();
    expect(read().problems, isEmpty);
    expect(files().single.lengthSync(), lessThan(400 * 1024));
  });

  group('notices', () {
    late List<String> lines;
    setUp(() {
      final log = open();
      for (var i = 0; i < 6; i++) {
        wait(const Duration(seconds: 10));
        log.alive();
      }
      lines = files().single.readAsLinesSync();
    });
    List<String> problems() =>
        NightRecord.parse(utf8.encode('${lines.join('\n')}\n')).problems;

    test('nothing wrong', () => expect(problems(), isEmpty));
    test('a removed line', () {
      lines.removeAt(3);
      expect(problems().single, contains('lines are missing'));
    });
    test('a missing beginning', () {
      lines.removeAt(0);
      expect(problems().single, contains('beginning is missing'));
    });
    test('a broken line in the middle', () {
      lines[3] = lines[3].substring(5);
      expect(problems().single, contains('line 4 cannot be read'));
    });
    test('a broken last line that no kill explains', () {
      lines.last = 'x';
      expect(problems().single, contains('line 7 cannot be read'));
    });
    test('a word it does not know', () {
      lines[3] = lines[3].replaceAll('alive', 'asleep');
      expect(problems().single, contains('line 4 cannot be read'));
    });
    test('a clock that was moved back', () {
      final log = open();
      wait(const Duration(minutes: -5));
      log.alive();
      lines = files().single.readAsLinesSync();
      expect(problems().single, contains('clock was changed'));
    });
    test('an empty file', () {
      expect(NightRecord.parse([]).problems.single, contains('empty'));
    });
  });
}
