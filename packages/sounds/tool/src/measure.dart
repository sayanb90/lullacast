import 'dart:math' as math;
import 'dart:typed_data';

/// Every sound is set to this, so changing sound never changes the volume.
const targetLufs = -23.0;

/// No peak goes above this, in dBTP.
const peakCeiling = -6.0;

double toDb(double amplitude) => 20 * math.log(amplitude) / math.ln10;

class _Biquad {
  _Biquad(this.b0, this.b1, this.b2, this.a1, this.a2);
  final double b0, b1, b2, a1, a2;
  double _s1 = 0, _s2 = 0;

  double run(double x) {
    final y = b0 * x + _s1;
    _s1 = b1 * x - a1 * y + _s2;
    _s2 = b2 * x - a2 * y;
    return y;
  }
}

/// The two filters of ITU-R BS.1770, worked out for any sample rate.
List<_Biquad> _kWeighting(int rate) {
  var k = math.tan(math.pi * 1681.974450955533 / rate);
  var q = 0.7071752369554196;
  final vh = math.pow(10, 3.999843853973347 / 20).toDouble();
  final vb = math.pow(vh, 0.4996667741545416).toDouble();
  var a0 = 1 + k / q + k * k;
  final shelf = _Biquad(
    (vh + vb * k / q + k * k) / a0,
    2 * (k * k - vh) / a0,
    (vh - vb * k / q + k * k) / a0,
    2 * (k * k - 1) / a0,
    (1 - k / q + k * k) / a0,
  );
  k = math.tan(math.pi * 38.13547087602444 / rate);
  q = 0.5003270373238773;
  a0 = 1 + k / q + k * k;
  return [
    shelf,
    _Biquad(1, -2, 1, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0),
  ];
}

/// Loudness of one speaker's worth of sound, as ITU-R BS.1770 and EBU R 128
/// measure it.
class Loudness {
  factory Loudness.of(Float64List samples, int rate) {
    final filters = _kWeighting(rate);
    final step = rate ~/ 10;
    final tenths = <double>[];
    var sum = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final y = filters[1].run(filters[0].run(samples[i]));
      sum += y * y;
      if ((i + 1) % step == 0) {
        tenths.add(sum / step);
        sum = 0;
      }
    }
    final blocks = [
      for (var i = 3; i < tenths.length; i++)
        (tenths[i] + tenths[i - 1] + tenths[i - 2] + tenths[i - 3]) / 4,
    ];
    double mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
    final heard = blocks.where((p) => _lufs(p) > -70).toList();
    if (heard.isEmpty) return const Loudness._(-70, -70);
    final gate = _lufs(mean(heard)) - 10;
    return Loudness._(
      _lufs(mean(heard.where((p) => _lufs(p) > gate))),
      _lufs(blocks.reduce(math.max)),
    );
  }

  const Loudness._(this.integrated, this.loudestMoment);

  static double _lufs(double power) =>
      power <= 0 ? -200 : -0.691 + 10 * math.log(power) / math.ln10;

  /// Of the whole sound, in LUFS.
  final double integrated;

  /// Of the loudest 0.4 seconds, in LUFS.
  final double loudestMoment;
}

/// The highest peak in dBTP, looking between the samples as well as at them.
/// The end is taken to run into the start.
double truePeak(Float64List samples) {
  const reach = 12;
  final n = samples.length;
  var peak = 0.0;
  for (final x in samples) {
    peak = math.max(peak, x.abs());
  }
  for (final shift in const [0.25, 0.5, 0.75]) {
    final taps = Float64List(2 * reach);
    for (var i = 0; i < taps.length; i++) {
      final x = i - reach + 1 - shift;
      final window = 0.5 + 0.5 * math.cos(math.pi * x / reach);
      taps[i] = math.sin(math.pi * x) / (math.pi * x) * window;
    }
    for (var i = 0; i < n; i++) {
      var y = 0.0;
      for (var t = 0; t < taps.length; t++) {
        y += taps[t] * samples[(i + t - reach + 1) % n];
      }
      peak = math.max(peak, y.abs());
    }
  }
  return toDb(peak);
}

/// How sharply the sound bends at each sample. Smooth sound bends little; a
/// click, a cut or a missing sample bends hard.
double _bend(Float64List s, int i) {
  final n = s.length;
  double at(int k) => s[(i + k) % n];
  return (at(0) - 4 * at(1) + 6 * at(2) - 4 * at(3) + at(4)).abs();
}

/// The hardest bend across the join, against the hardest in the second either
/// side of it. At or below about 1, the join is no different from the music
/// around it.
double joinRoughness(Float64List samples, int rate) {
  final n = samples.length;
  var join = 0.0;
  for (var i = n - 4; i < n; i++) {
    join = math.max(join, _bend(samples, i));
  }
  var around = 0.0;
  for (var i = n - rate; i < n - 4; i++) {
    around = math.max(around, _bend(samples, i));
  }
  for (var i = 0; i < rate; i++) {
    around = math.max(around, _bend(samples, i));
  }
  return join / around;
}

/// How much further the level moves across the join than it ever does inside the
/// sound, in dB from one 0.1 s to the next. A note that starts a tune is a step
/// too, so a join is only wrong when nothing else in the sound is like it.
double joinStep(Float64List samples, int rate) {
  final w = rate ~/ 10;
  final levels = [
    for (var from = 0; from + w <= samples.length; from += w)
      10 *
          math.log(
            Float64List.sublistView(
                      samples,
                      from,
                      from + w,
                    ).fold(0.0, (sum, x) => sum + x * x) /
                    w +
                1e-9,
          ) /
          math.ln10,
  ];
  var inside = 0.0;
  for (var i = 1; i < levels.length; i++) {
    inside = math.max(inside, (levels[i] - levels[i - 1]).abs());
  }
  return (levels.first - levels.last).abs() - inside;
}

/// The longest run of samples too quiet to be anything but silence, in
/// seconds, counting a run that carries on over the join.
double longestSilence(Float64List samples, int rate) {
  var longest = 0;
  var run = 0;
  for (var i = 0; i < 2 * samples.length; i++) {
    run = samples[i % samples.length].abs() < 0.00005 ? run + 1 : 0;
    longest = math.max(longest, run);
  }
  return math.min(longest, samples.length) / rate;
}

/// Share of the power that lies above [cutoff], in dB. Lower is duller.
double shareAbove(Float64List samples, int rate, double cutoff) {
  final a = 1 - math.exp(-2 * math.pi * cutoff / rate);
  var y1 = 0.0, y2 = 0.0, all = 0.0, high = 0.0;
  for (final x in samples) {
    y1 += a * (x - y1);
    final h = x - y1;
    y2 += a * (h - y2);
    all += x * x;
    high += (h - y2) * (h - y2);
  }
  return 10 * math.log(high / all) / math.ln10;
}

String fixed(double v) => v.toStringAsFixed(1);

/// The row for one sound in the table in README.md.
String tableRow(String id, Float64List samples, int rate, int bytes) {
  final loudness = Loudness.of(samples, rate);
  return '| `$id` | ${fixed(samples.length / rate)} s '
      '| ${fixed(loudness.integrated)} | ${fixed(loudness.loudestMoment)} '
      '| ${fixed(truePeak(samples))} | ${(bytes / 1000).round()} kB |';
}
