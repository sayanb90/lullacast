import 'dart:convert';
import 'dart:io';

import 'link_watchdog.dart';
import 'signed_frames.dart';

enum NightPlatform { android, ios }

/// What was heard, or what the tester played.
enum NightSound { cry, whine, movement }

enum HeatState { normal, warm, hot, critical }

enum NightEvent {
  /// The app started (or came back after being killed).
  start,

  /// The person ended monitoring on purpose.
  stop,

  /// Nothing new, but the app is still working.
  alive,
  link,
  mic,

  /// The Caregiver's phone started or stopped ringing.
  alarm,
  detection,
  clip,
  video,
  talk,

  /// The Station started or stopped playing a sound, such as a lullaby.
  playing,
  battery,
  heat,

  /// The Station's clock, as read on the Caregiver's phone.
  clock,
}

/// What one phone writes down during a night run. `tool/check_night_runs.dart`
/// reads it.
///
/// It holds only times, numbers, yes or no, and words from the enums above. No
/// method takes text, so no name, address, code or secret can get in.
///
/// Each event is one short line, on disk before the call returns, so a killed
/// app loses at most the line it was writing. The methods may be called on
/// every heartbeat: only changes are written. Logging never throws, because a
/// full disk must not stop the monitor. The check notices the missing lines.
class NightLog {
  NightLog._(this._file, this._now);

  /// Opens the log to use when monitoring starts, in [folder].
  ///
  /// After a crash or a flat battery it carries on in the same file, so that
  /// the gap shows. After a deliberate stop, or half a day later, it starts a
  /// new file. Null if the phone cannot write there.
  static NightLog? open(
    Directory folder, {
    required LinkRole role,
    required NightPlatform platform,
    DateTime Function() now = DateTime.now,
  }) {
    try {
      folder.createSync(recursive: true);
      final log = NightLog._(
        _fileFor(folder, role, now()).openSync(mode: FileMode.append),
        now,
      );
      log._endTornLine();
      log._write(NightEvent.start, {
        'role': role.name,
        'platform': platform.name,
      });
      return log;
    } on FileSystemException {
      return null;
    }
  }

  static File _fileFor(Directory folder, LinkRole role, DateTime now) {
    final earlier = [
      for (final f in folder.listSync().whereType<File>())
        if (f.uri.pathSegments.last.startsWith('${role.name}-') &&
            f.path.endsWith('.jsonl'))
          f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    if (earlier.lastOrNull case final last?) {
      final entry = NightRecord.parse(last.readAsBytesSync()).last;
      if (entry != null &&
          entry.event != NightEvent.stop &&
          now.difference(entry.at).abs() < const Duration(hours: 12)) {
        return last;
      }
    }
    final stamp = now.toUtc().toIso8601String().replaceAll(
      RegExp('[^0-9]'),
      '',
    );
    return File('${folder.path}/${role.name}-${stamp.substring(0, 14)}.jsonl');
  }

  /// [alive] writes a line when nothing else was written for about this long.
  static const aliveEvery = Duration(seconds: 10);
  static const _clockEvery = Duration(minutes: 1);

  /// A little less than [aliveEvery], so that a heartbeat arriving a moment
  /// early is not skipped.
  static const _aliveAfter = Duration(seconds: 9);
  static const _detectionEvery = Duration(seconds: 5);

  final RandomAccessFile _file;
  final DateTime Function() _now;
  final _state = <NightEvent, String>{};
  final _detectedAt = <NightSound, DateTime>{};
  DateTime? _wroteAt;
  DateTime? _clockAt;
  int _number = 0;
  bool _closed = false;

  /// Call from the code that does the work (the Station's heartbeat, the
  /// Caregiver's tick), never from a timer of its own. Otherwise a stuck
  /// monitor would look alive.
  void alive() {
    if (_due(_wroteAt, _aliveAfter)) _write(NightEvent.alive);
  }

  void link(LinkHealth health) =>
      _change(NightEvent.link, {'health': health.name});
  void mic({required bool hearing}) => _change(NightEvent.mic, {'on': hearing});

  /// Call only when the phone really starts or stops ringing.
  void alarm({required bool ringing}) =>
      _change(NightEvent.alarm, {'on': ringing});
  void video({required bool on}) => _change(NightEvent.video, {'on': on});
  void talk({required bool on}) => _change(NightEvent.talk, {'on': on});
  void playing({required bool on}) => _change(NightEvent.playing, {'on': on});
  void battery({required int percent, required bool charging}) =>
      _change(NightEvent.battery, {'percent': percent, 'charging': charging});
  void heat(HeatState state) => _change(NightEvent.heat, {'state': state.name});

  /// The tester played a recording near the Station.
  void clip(NightSound sound) => _write(NightEvent.clip, {'sound': sound.name});

  /// A sound that goes on is written every few seconds at most.
  void detection(NightSound sound) {
    if (!_due(_detectedAt[sound], _detectionEvery)) return;
    _detectedAt[sound] = _now();
    _write(NightEvent.detection, {'sound': sound.name});
  }

  /// On the Caregiver's phone: the time the Station put in a heartbeat, as it
  /// arrives. Without it nothing can place the two logs on one clock.
  void stationClock(DateTime station) {
    if (!_due(_clockAt, _clockEvery)) return;
    _clockAt = _now();
    _write(NightEvent.clock, {'station': station.millisecondsSinceEpoch});
  }

  /// Monitoring ended on purpose. Never call it for a crash or an error.
  void stop() {
    if (_closed) return;
    _write(NightEvent.stop);
    _closed = true;
    try {
      _file.closeSync();
    } on FileSystemException {
      // Nothing left to lose.
    }
  }

  /// Uses the size of the difference, because the phone's clock may move back.
  bool _due(DateTime? last, Duration every) =>
      last == null || _now().difference(last).abs() >= every;

  void _change(NightEvent event, Map<String, Object> values) {
    final state = jsonEncode(values);
    if (_state[event] == state) return;
    _state[event] = state;
    _write(event, values);
  }

  void _write(NightEvent event, [Map<String, Object> values = const {}]) {
    if (_closed) return;
    final now = _wroteAt = _now();
    final line = jsonEncode({
      't': now.millisecondsSinceEpoch,
      'n': _number++,
      'e': event.name,
      ...values,
    });
    try {
      _file
        ..writeStringSync('$line\n')
        ..flushSync();
    } on FileSystemException {
      // The number is used up, so the check sees that a line is missing.
    }
  }

  void _endTornLine() {
    if (_file.lengthSync() == 0) return;
    final reader = File(_file.path).openSync();
    try {
      reader.setPositionSync(reader.lengthSync() - 1);
      if (reader.readByteSync() != 0x0A) _file.writeStringSync('\n');
    } finally {
      reader.closeSync();
    }
  }
}

/// One line of a [NightLog]. Fields that do not belong to [event] are null.
class NightEntry {
  const NightEntry._({
    required this.at,
    required this.number,
    required this.event,
    this.role,
    this.platform,
    this.health,
    this.sound,
    this.on,
    this.station,
  });

  /// By the clock of the phone that wrote it.
  final DateTime at;

  /// Counts up from 0 at each [NightEvent.start].
  final int number;
  final NightEvent event;
  final LinkRole? role;
  final NightPlatform? platform;
  final LinkHealth? health;
  final NightSound? sound;
  final bool? on;
  final DateTime? station;

  /// Throws if [line] is not exactly what a [NightLog] writes.
  static NightEntry _parse(String line) {
    final json = jsonDecode(line) as Map<String, Object?>;
    final event = NightEvent.values.byName(json['e'] as String);
    final entry = NightEntry._(
      at: _time(json['t']),
      number: json['n'] as int,
      event: event,
      role: event == NightEvent.start
          ? LinkRole.values.byName(json['role'] as String)
          : null,
      platform: event == NightEvent.start
          ? NightPlatform.values.byName(json['platform'] as String)
          : null,
      health: event == NightEvent.link
          ? LinkHealth.values.byName(json['health'] as String)
          : null,
      sound: event == NightEvent.clip || event == NightEvent.detection
          ? NightSound.values.byName(json['sound'] as String)
          : null,
      on: switch (event) {
        NightEvent.mic ||
        NightEvent.alarm ||
        NightEvent.video ||
        NightEvent.talk ||
        NightEvent.playing => json['on'] as bool,
        _ => null,
      },
      station: event == NightEvent.clock ? _time(json['station']) : null,
    );
    if (event == NightEvent.battery) {
      json['percent'] as int;
      json['charging'] as bool;
    }
    if (event == NightEvent.heat) {
      HeatState.values.byName(json['state'] as String);
    }
    return entry;
  }

  static DateTime _time(Object? milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds as int, isUtc: true);
}

/// A [NightLog] read back, with everything that is wrong with it as a file.
class NightRecord {
  const NightRecord._(this.entries, this.problems);

  final List<NightEntry> entries;

  /// In plain words. An app killed in the middle of a line is not a problem.
  final List<String> problems;

  NightEntry? get last => entries.lastOrNull;

  factory NightRecord.parse(List<int> bytes) {
    final entries = <NightEntry>[];
    final problems = <String>[];
    int? torn;
    final lines = const LineSplitter().convert(
      utf8.decode(bytes, allowMalformed: true),
    );
    for (final (i, line) in lines.indexed) {
      final NightEntry entry;
      try {
        entry = NightEntry._parse(line);
      } catch (_) {
        if (torn != null) problems.add('line $torn cannot be read');
        torn = i + 1;
        continue;
      }
      final starts = entry.event == NightEvent.start;
      // Only a kill explains a broken line, and then the app starts again.
      if (torn != null && !starts) problems.add('line $torn cannot be read');
      if (starts ? entry.number != 0 : entries.isEmpty) {
        problems.add('the beginning is missing');
      } else if (!starts &&
          torn == null &&
          entry.number != entries.last.number + 1) {
        problems.add('lines are missing before line ${i + 1}');
      }
      torn = null;
      if (entries.isNotEmpty &&
          entries.last.at.difference(entry.at) > const Duration(seconds: 5)) {
        problems.add(
          'the time jumps back at line ${i + 1}, so the phone\'s clock was '
          'changed (set it to automatic)',
        );
      }
      entries.add(entry);
    }
    // A broken last line that did get its line end was not cut off by a kill.
    if (torn != null && bytes.last == 0x0A) {
      problems.add('line $torn cannot be read');
    }
    if (entries.isEmpty) problems.add('it is empty');
    return NightRecord._(entries, problems);
  }
}
