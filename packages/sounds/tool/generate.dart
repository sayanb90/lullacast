import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:lullacast_sounds/lullacast_sounds.dart';

import 'src/flac.dart';
import 'src/measure.dart';
import 'src/scores.dart';
import 'src/synth.dart';

/// Makes every sound in the catalogue and prints the table for README.md.
///
///     dart run tool/generate.dart
///
/// Needs ffmpeg, only to compress what this code has already made.
Future<void> main() async {
  final assets = File.fromUri(Platform.script).parent.parent.uri
      .resolve('assets/');
  final rows = await Future.wait([
    for (final sound in sounds)
      Isolate.run(() => _make(sound.id, assets.resolve(sound.fileName))),
  ]);
  rows.forEach(stdout.writeln);
}

Future<String> _make(String id, Uri file) async {
  final loop = scores[id]!();
  final loudness = Loudness.of(loop.samples, sampleRate).integrated;
  loop.scale(math.pow(10, (targetLufs - loudness) / 20).toDouble());
  final peak = truePeak(loop.samples);
  if (peak > peakCeiling) {
    throw StateError('$id peaks at ${fixed(peak)} dBTP: soften its loud notes');
  }

  final pcm = Int16List.fromList([
    for (final x in loop.samples) (x * 32767).round(),
  ]);
  final path = File.fromUri(file).path;
  final ffmpeg = await Process.start('ffmpeg', [
    ...['-v', 'error', '-y', '-f', 's16le', '-ar', '$sampleRate', '-ac', '1'],
    ...['-i', '-', '-fflags', '+bitexact', '-flags:a', '+bitexact'],
    ...['-compression_level', '12', path],
  ]);
  ffmpeg.stdin.add(pcm.buffer.asUint8List());
  await ffmpeg.stdin.close();
  await stderr.addStream(ffmpeg.stderr);
  if (await ffmpeg.exitCode != 0) throw StateError('ffmpeg failed on $id');

  final bytes = File(path).readAsBytesSync();
  return tableRow(id, Flac.parse(bytes).samples, sampleRate, bytes.length);
}
