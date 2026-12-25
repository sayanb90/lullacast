import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:lullacast_sounds/lullacast_sounds.dart';
import 'package:test/test.dart';

import '../tool/src/flac.dart';
import '../tool/src/measure.dart';

/// These measure the files that ship, not what the generator meant to make.
void main() {
  final readme = File('README.md').readAsStringSync();

  for (final sound in sounds) {
    group(sound.id, () {
      final bytes = File('assets/${sound.fileName}').readAsBytesSync();
      final flac = Flac.parse(bytes);
      final samples = flac.samples;
      final rate = flac.rate;

      test('decodes to exactly what was encoded', () {
        expect(md5.convert(flac.pcm.buffer.asUint8List()).bytes, flac.md5);
      });

      test('is as long as the catalogue says, to the sample', () {
        expect(
          samples.length * Duration.microsecondsPerSecond,
          sound.length.inMicroseconds * rate,
        );
      });

      test('comes round with no click, gap or jump', () {
        expect(joinRoughness(samples, rate), lessThan(1));
        expect(joinStep(samples, rate), lessThan(1));
        expect(longestSilence(samples, rate), lessThan(0.01));
      });

      test('sits at the shared loudness with no sudden peaks', () {
        final loudness = Loudness.of(samples, rate);
        expect(loudness.integrated, closeTo(targetLufs, 0.1));
        expect(loudness.loudestMoment, lessThan(targetLufs + 7));
        expect(truePeak(samples), lessThanOrEqualTo(peakCeiling));
      });

      test('has no harsh highs', () {
        expect(shareAbove(samples, rate, 5000), lessThan(-20));
      });

      test('has its real numbers in README.md', () {
        expect(
          readme,
          contains(tableRow(sound.id, samples, rate, bytes.length)),
        );
      });
    });
  }

  // A check that cannot fail proves nothing.
  group('the join check notices', () {
    final flac = Flac.parse(
      File('assets/${sounds.first.fileName}').readAsBytesSync(),
    );
    final good = flac.samples;
    final rate = flac.rate;

    test('a click', () {
      final bad = Float64List.fromList(good)..last += 0.01;
      expect(joinRoughness(bad, rate), greaterThan(1));
    });

    test('the silence a lossy format adds', () {
      final bad = Float64List(good.length + 1105)..setAll(1105, good);
      expect(longestSilence(bad, rate), greaterThan(0.01));
    });

    test('a loop cut off part of the way through', () {
      final bad = Float64List.sublistView(good, 0, rate * 40);
      expect(joinRoughness(bad, rate), greaterThan(1));
    });

    test('a fade left in the file', () {
      final hush = Flac.parse(File('assets/soft-hush.flac').readAsBytesSync());
      final bad = hush.samples;
      for (var i = 0; i < rate * 6; i++) {
        bad[i] *= fadeInVolume(Duration(microseconds: i * 1000000 ~/ rate));
      }
      expect(joinStep(bad, rate), greaterThan(1));
    });
  });
}
