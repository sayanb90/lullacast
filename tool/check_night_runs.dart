/// Says whether the night runs in `night-runs/` prove that the Station works.
///
///     dart run tool/check_night_runs.dart
///
/// Exits 0 only if they do. `night-runs/README.md` explains the rules.
library;

import 'dart:io';

import 'package:lullacast_core/lullacast_core.dart';

/// How long after the last sign of listening the alarm may come. The promise is
/// about 30 seconds. The rest covers what a log cannot show: its last line may
/// be 10 seconds older than the failure, and the phones act on timers of a few
/// seconds.
const allowance = Duration(seconds: 45);

const neededListening = Duration(hours: 8);

/// How long after a clip its detection may come.
const detectWithin = Duration(seconds: 30);

/// A working phone writes a line every [NightLog.aliveEvery]. Beyond twice that
/// the time does not count as listening.
const _quiet = Duration(seconds: 20);

/// How far apart the same moment may be in the two logs once their clocks are
/// matched.
const _slack = Duration(seconds: 5);

/// Both phones report a problem only after it has lasted this long.
const _noticedAfter = Duration(seconds: 10);

final _forever = DateTime.utc(9999);

void main(List<String> arguments) {
  final folder = arguments.isEmpty
      ? Directory.fromUri(Platform.script.resolve('../night-runs'))
      : Directory(arguments.single);
  exitCode = checkNightRuns(folder, stdout) ? 0 : 1;
}

/// Writes the verdict on every night in [folder] to [out].
bool checkNightRuns(Directory folder, StringSink out) {
  final nights = <Night>[];
  final problems = <String>[];
  final inside = folder.existsSync() ? folder.listSync() : <FileSystemEntity>[]
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final entry in inside) {
    if (entry is Directory) {
      nights.add(Night.read(entry));
    } else if (entry.path.endsWith('.jsonl')) {
      problems.add(
        '${_name(entry)} is not in a folder of its own night, so it was not '
        'checked.',
      );
    }
  }
  for (final night in nights) {
    out.writeln('${night.problems.isEmpty ? 'PASS' : 'FAIL'}  ${night.name}');
    for (final line in [...night.facts, ...night.problems]) {
      out.writeln('      $line');
    }
  }

  final failed = nights.where((n) => n.problems.isNotEmpty).length;
  if (failed > 0) problems.add('$failed of ${nights.length} nights failed.');
  final passed = nights.where((n) => n.problems.isEmpty);
  for (final (platform, name) in [
    (NightPlatform.android, 'Android phone'),
    (NightPlatform.ios, 'iPhone'),
  ]) {
    if (!passed.any((n) => n.platform == platform)) {
      problems.add('There is no passing night with an $name as the Station.');
    }
  }
  for (final sound in [NightSound.cry, NightSound.whine]) {
    if (passed.isNotEmpty && !passed.any((n) => n.played.contains(sound))) {
      problems.add('No recorded ${sound.name} was played on a passing night.');
    }
  }
  for (final problem in problems) {
    out.writeln('FAIL  $problem');
  }
  if (problems.isEmpty) out.writeln('PASS  Every night run is good.');
  return problems.isEmpty;
}

String _name(FileSystemEntity e) =>
    e.uri.pathSegments.lastWhere((s) => s.isNotEmpty);

/// One night: a folder with the Station's log and the Caregiver's log.
class Night {
  Night._(this.name);

  factory Night.read(Directory folder) {
    final night = Night._(_name(folder));
    final logs = <LinkRole, List<NightEntry>>{};
    final files = [
      for (final f in folder.listSync().whereType<File>())
        if (f.path.endsWith('.jsonl')) f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final record = NightRecord.parse(file.readAsBytesSync());
      final name = _name(file);
      night.problems.addAll([
        for (final p in record.problems) '$name is damaged: $p.',
      ]);
      final starts = record.entries.where((e) => e.event == NightEvent.start);
      if (starts.isEmpty) continue;
      final role = starts.first.role!;
      final platform = starts.first.platform!;
      if (starts.any((e) => e.role != role || e.platform != platform)) {
        night.problems.add('$name contradicts itself about which phone it is.');
      }
      if (logs.containsKey(role)) {
        night.problems.add(
          'There are two logs from a ${_phone(role)}. Keep one night in each '
          'folder.',
        );
      }
      logs[role] = record.entries;
      if (role == LinkRole.station) night.platform = platform;
    }
    for (final role in LinkRole.values) {
      if (!logs.containsKey(role)) {
        night.problems.add('The ${_phone(role)}\'s log is missing.');
      }
    }
    // Judging a night on logs that cannot be trusted would only mislead.
    if (night.problems.isEmpty) {
      night._judge(logs[LinkRole.station]!, logs[LinkRole.caregiver]!);
    }
    return night;
  }

  static String _phone(LinkRole role) => switch (role) {
    LinkRole.station => 'Station',
    LinkRole.caregiver => 'Caregiver',
  };

  final String name;
  NightPlatform? platform;
  final played = <NightSound>{};
  final facts = <String>[];
  final problems = <String>[];

  void _judge(List<NightEntry> stationLog, List<NightEntry> caregiverLog) {
    final clocks = [
      for (final e in caregiverLog)
        if (e.station case final station?) (here: e.at, station: station),
    ]..sort((a, b) => a.station.compareTo(b.station));
    if (clocks.isEmpty) {
      problems.add(
        'The Caregiver\'s log never notes the Station\'s clock, so the two logs '
        'cannot be compared.',
      );
      return;
    }
    // The Station was working when it sent each of these.
    final strangers = clocks.where(
      (c) =>
          !stationLog.any((e) => e.at.difference(c.station).abs() <= allowance),
    );
    if (strangers.isNotEmpty) {
      problems.add(
        'The logs contradict each other: the Caregiver heard from the Station '
        '${strangers.length} times when the Station\'s log has nothing. They '
        'may be from different nights.',
      );
      return;
    }

    // From here on, every time is by the Caregiver's clock.
    final station = [
      for (final e in stationLog) (at: _toCaregiver(e.at, clocks), entry: e),
    ];
    final live = _liveTimes(caregiverLog);
    if (live.isEmpty) {
      problems.add('The Caregiver never heard the Station.');
      return;
    }
    final start = live.first.from;
    final stationStopped = station.last.entry.event == NightEvent.stop;
    final stationEnd = stationStopped
        ? station.last.at
        // Long enough to see whether the alarm came.
        : station.last.at.add(allowance);
    final caregiverEnd = caregiverLog.last.event == NightEvent.stop
        ? caregiverLog.last.at
        : _forever;
    final end = stationEnd.isBefore(caregiverEnd) ? stationEnd : caregiverEnd;
    String when(DateTime t) => '${_say(t.difference(start))} into the night';

    final stationGaps = _stationGaps(station);
    final asleep = _silences([for (final e in caregiverLog) (e.at, e.event)]);
    final gaps = _merge(
      [...stationGaps, ..._linkGaps(caregiverLog)],
      start,
      end,
    );
    final alarms = [
      for (final e in caregiverLog)
        if (e.event == NightEvent.alarm && e.on!) e.at,
    ];
    var alarmed = 0;
    for (final gap in gaps.where((g) => g.length >= allowance)) {
      final alarm = alarms
          .where((a) => !a.isBefore(gap.from.subtract(_slack)))
          .where((a) => a.isBefore(gap.to.add(_slack)))
          .firstOrNull;
      final late = alarm?.difference(gap.from);
      if (late != null && late <= allowance) {
        alarmed++;
        continue;
      }
      problems.add(
        '${when(gap.from)}, listening stopped for ${_say(gap.length)} '
        '(${gap.why}) and the Caregiver\'s alarm '
        '${late == null ? 'never rang' : 'rang only after ${_say(late)}'}. '
        'The limit is ${_say(allowance)}.',
      );
    }
    for (final gap in _merge(asleep, start, end)) {
      if (gap.length < allowance) continue;
      problems.add(
        '${when(gap.from)}, the Caregiver\'s own app was not working for '
        '${_say(gap.length)}, so it could not have raised an alarm.',
      );
    }
    for (final gap in _merge(stationGaps, start, _forever)) {
      final from = gap.from.add(allowance);
      final to = gap.to.subtract(_slack);
      if (live.any((l) => l.from.isBefore(to) && l.to.isAfter(from))) {
        problems.add(
          'The logs contradict each other: the Caregiver\'s phone showed '
          '"Listening" although, from ${when(gap.from)}, the Station was not '
          'listening (${gap.why}).',
        );
      }
    }

    var listened = end.difference(start);
    for (final gap in _merge(
      [...stationGaps, ..._linkGaps(caregiverLog), ...asleep],
      start,
      end,
    )) {
      listened -= gap.length;
    }
    if (listened < neededListening) {
      problems.add(
        'It listened for ${_say(listened)}. It has to be at least '
        '${_say(neededListening)}, not counting gaps.',
      );
    }
    facts.add(
      '${platform == NightPlatform.ios ? 'iPhone' : 'Android'} Station, '
      'listened for ${_say(listened)}, $alarmed gaps with an alarm in time.',
    );

    _judgeClips([
      ...station,
      for (final e in caregiverLog) (at: e.at, entry: e),
    ], station);

    int used(Iterable<_Timed> log, NightEvent event) => log
        .where((e) => e.entry.event == event && e.entry.on!)
        .where((e) => !e.at.isBefore(start) && !e.at.isAfter(end))
        .length;
    final caregiver = [for (final e in caregiverLog) (at: e.at, entry: e)];
    final asked = used(caregiver, NightEvent.video);
    final shown = used(station, NightEvent.video);
    if (asked < 2 || shown < 2) {
      problems.add(
        'Video has to be used at least twice. The Caregiver asked for it '
        '$asked times and the Station\'s camera came on $shown times.',
      );
    }
    if (used(caregiver, NightEvent.talk) == 0) {
      problems.add('Talk-back was never used.');
    }
    if (used(station, NightEvent.playing) == 0) {
      problems.add('The Station never played a lullaby.');
    }
  }

  /// Each clip needs a detection of its own, so that one cannot stand for two.
  void _judgeClips(Iterable<_Timed> all, List<_Timed> station) {
    final clips = [
      for (final e in all)
        if (e.entry.event == NightEvent.clip) e,
    ]..sort((a, b) => a.at.compareTo(b.at));
    final detections = [
      for (final e in station)
        if (e.entry.event == NightEvent.detection) e,
    ];
    if (clips.isEmpty) problems.add('No recorded clip was played.');
    final missed = <NightSound, int>{};
    for (final clip in clips) {
      final sound = clip.entry.sound!;
      played.add(sound);
      final i = detections.indexWhere(
        (d) =>
            d.entry.sound == sound &&
            !d.at.isBefore(clip.at.subtract(_slack)) &&
            !d.at.isAfter(clip.at.add(detectWithin)),
      );
      if (i < 0) {
        missed[sound] = (missed[sound] ?? 0) + 1;
      } else {
        detections.removeAt(i);
      }
    }
    for (final MapEntry(key: sound, value: count) in missed.entries) {
      final of = clips.where((c) => c.entry.sound == sound).length;
      problems.add(
        '$count of $of played ${sound.name} clips were not detected within '
        '${_say(detectWithin)}.',
      );
    }
    facts.add(
      '${clips.length} clips played, ${detections.length} other detections.',
    );
  }
}

typedef _Timed = ({DateTime at, NightEntry entry});
typedef _Clock = ({DateTime here, DateTime station});

class _Gap {
  _Gap(this.from, this.to, this.why);
  final DateTime from;
  final DateTime to;
  final String why;
  Duration get length => to.difference(from);
}

/// Puts a Station time on the Caregiver's clock, using the five readings
/// nearest to it. Their median ignores a heartbeat that arrived late.
DateTime _toCaregiver(DateTime t, List<_Clock> clocks) {
  var low = 0;
  var high = clocks.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    clocks[middle].station.isBefore(t) ? low = middle + 1 : high = middle;
  }
  Duration away(_Clock c) => c.station.difference(t).abs();
  final near = clocks.sublist(
    (low - 5).clamp(0, clocks.length),
    (low + 5).clamp(0, clocks.length),
  )..sort((a, b) => away(a).compareTo(away(b)));
  final behind = [for (final c in near.take(5)) c.here.difference(c.station)]
    ..sort();
  return t.add(behind[behind.length ~/ 2]);
}

/// When a phone's app was not working, by its own log. A log that simply ends
/// is silent for ever.
List<_Gap> _silences(List<(DateTime, NightEvent)> log) {
  final gaps = <_Gap>[];
  for (var i = 1; i < log.length; i++) {
    final (from, before) = log[i - 1];
    final (to, event) = log[i];
    if (event == NightEvent.start) {
      final why = before == NightEvent.stop ? 'stopped by hand' : 'app died';
      gaps.add(_Gap(from, to, why));
    } else if (to.difference(from) > _quiet) {
      gaps.add(_Gap(from, to, 'nothing in its log'));
    }
  }
  final (last, event) = log.last;
  final why = event == NightEvent.stop ? 'stopped by hand' : 'its log ends';
  return gaps..add(_Gap(last, _forever, why));
}

/// When the Station was not listening, by its own log.
List<_Gap> _stationGaps(List<_Timed> log) {
  const dead = 'its microphone was not hearing';
  final gaps = _silences([for (final e in log) (e.at, e.entry.event)]);
  DateTime? deafFrom;
  for (final (:at, :entry) in log) {
    if (entry.event == NightEvent.start) {
      deafFrom ??= at;
    } else if (entry.event == NightEvent.mic && !entry.on!) {
      deafFrom ??= at.subtract(_noticedAfter);
    } else if (entry.event == NightEvent.mic && deafFrom != null) {
      gaps.add(_Gap(deafFrom, at, dead));
      deafFrom = null;
    }
  }
  if (deafFrom != null) gaps.add(_Gap(deafFrom, _forever, dead));
  return gaps;
}

/// When the Caregiver's phone did not claim to be listening.
List<_Gap> _linkGaps(List<NightEntry> log) {
  final gaps = <_Gap>[];
  DateTime? from = log.first.at;
  for (final e in log) {
    if (e.event == NightEvent.start) {
      from ??= e.at;
    } else if (e.health == LinkHealth.live) {
      if (from != null) gaps.add(_Gap(from, e.at, 'connection lost'));
      from = null;
    } else if (e.health != null) {
      from ??= e.health == LinkHealth.unsteady
          ? e.at.subtract(_noticedAfter)
          : e.at;
    }
  }
  if (from != null) gaps.add(_Gap(from, _forever, 'connection lost'));
  return gaps;
}

/// When the Caregiver's phone showed "Listening".
List<({DateTime from, DateTime to})> _liveTimes(List<NightEntry> log) {
  final times = <({DateTime from, DateTime to})>[];
  DateTime? from;
  var last = log.first.at;
  for (final e in log) {
    final ends =
        e.event == NightEvent.start ||
        e.event == NightEvent.stop ||
        (e.health != null && e.health != LinkHealth.live);
    if (from != null && ends) {
      times.add((from: from, to: e.event == NightEvent.start ? last : e.at));
      from = null;
    }
    if (e.health == LinkHealth.live) from ??= e.at;
    last = e.at;
  }
  if (from != null) times.add((from: from, to: last));
  return times;
}

/// Joins the gaps that touch, and keeps only what lies between [start] and
/// [end].
List<_Gap> _merge(List<_Gap> gaps, DateTime start, DateTime end) {
  final merged = <_Gap>[];
  for (final gap in [...gaps]..sort((a, b) => a.from.compareTo(b.from))) {
    final from = gap.from.isBefore(start) ? start : gap.from;
    final to = gap.to.isAfter(end) ? end : gap.to;
    if (!from.isBefore(to)) continue;
    if (merged.isEmpty || from.isAfter(merged.last.to)) {
      merged.add(_Gap(from, to, gap.why));
      continue;
    }
    final last = merged.removeLast();
    merged.add(
      _Gap(
        last.from,
        to.isAfter(last.to) ? to : last.to,
        last.why.contains(gap.why) ? last.why : '${last.why}, ${gap.why}',
      ),
    );
  }
  return merged;
}

String _say(Duration exact) {
  final d = Duration(seconds: (exact.inMilliseconds / 1000).round());
  if (d.inSeconds < 120) return '${d.inSeconds} seconds';
  if (d.inMinutes < 120) return '${d.inMinutes} minutes';
  return '${d.inHours} h ${d.inMinutes % 60} min';
}
