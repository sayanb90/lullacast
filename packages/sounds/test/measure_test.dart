import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';

import '../tool/src/measure.dart';

Float64List tone(double frequency, double level, {double phase = 0}) =>
    Float64List.fromList([
      for (var i = 0; i < 48000 * 5; i++)
        level * math.sin(2 * math.pi * frequency * i / 48000 + phase),
    ]);

void main() {
  test('a full-scale 997 Hz tone reads -3.01 LUFS, as ITU-R BS.1770 says', () {
    expect(Loudness.of(tone(997, 1), 48000).integrated, closeTo(-3.01, 0.02));
  });

  test('silence does not drag the loudness down', () {
    final sound = tone(997, 0.1);
    final half = Float64List(sound.length * 2)..setAll(0, sound);
    expect(
      Loudness.of(half, 48000).integrated,
      closeTo(Loudness.of(sound, 48000).integrated, 0.2),
    );
  });

  test('a peak that falls between two samples is found', () {
    // Every sample of this tone lands 3 dB below its peak.
    final between = tone(12000, 0.5, phase: math.pi / 4);
    expect(truePeak(between), closeTo(toDb(0.5), 0.1));
  });
}
