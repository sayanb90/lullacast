import 'dart:math' as math;
import 'dart:typed_data';

/// 44.1 kHz is what Android recommends for FLAC, and every phone plays it.
const sampleRate = 44100;

/// Our own random numbers, so every run on every machine gives the same sound.
class Noise {
  Noise(this._state);
  int _state;

  /// Evenly spread between -1 and 1.
  double next() {
    _state ^= (_state << 13) & 0xFFFFFFFF;
    _state ^= _state >> 17;
    _state ^= (_state << 5) & 0xFFFFFFFF;
    return _state / 0x7FFFFFFF - 1;
  }
}

/// A sound whose end runs into its own beginning. A note that is still ringing
/// at the end carries on at the start, so there is no join to hear.
class Loop {
  Loop(double seconds) : samples = Float64List((seconds * sampleRate).round());

  Float64List samples;

  void _add(int start, int count, double Function(double t) at) {
    final n = samples.length;
    var i = start % n;
    for (var k = 0; k < count; k++) {
      samples[i] += at(k / sampleRate);
      if (++i == n) i = 0;
    }
  }

  /// Rings one string or tine: [partials] over [frequency], each dying away on
  /// its own, and damped once [hold] seconds have passed.
  void ring({
    required double at,
    required double frequency,
    required double hold,
    required double volume,
    required List<Partial> partials,
    required double attack,
  }) {
    const release = 0.45;
    final start = (at * sampleRate).round();
    for (final p in partials) {
      final f = frequency * p.ratio;
      if (f > 7000) continue;
      final w = 2 * math.pi * f;
      final heard = math.min(hold + release * 6, p.decay * 12);
      final count = (heard * sampleRate).round();
      _add(start, count, (t) {
        final rise = t < attack
            ? (1 - math.cos(math.pi * t / attack)) / 2
            : 1.0;
        // Struck notes lose most of their sound quickly, then sing on.
        final body =
            0.55 * math.exp(-t / (p.decay * 0.45)) +
            0.45 * math.exp(-t / p.decay);
        var damp = 1.0;
        if (t > hold) {
          final late = (t - hold) / release;
          damp = math.exp(-late * late);
        }
        // Two strings a hair apart: a slow, warm shimmer.
        final tone = 0.6 * math.sin(w * t) + 0.4 * math.sin(w * 1.0006 * t);
        return volume * p.level * rise * body * damp * tone;
      });
    }
  }

  /// A long soft chord note that swells in and out.
  void swell({
    required double at,
    required double frequency,
    required double length,
    required double overlap,
    required double volume,
  }) {
    const levels = [1.0, 0.32, 0.12, 0.04];
    // Mostly one steady tone. Three equal ones would pulse as they beat.
    const drift = [(0.9996, 0.12), (1.0, 0.76), (1.0005, 0.12)];
    final total = length + overlap;
    for (var h = 0; h < levels.length; h++) {
      for (var d = 0; d < drift.length; d++) {
        final w = 2 * math.pi * frequency * (h + 1) * drift[d].$1;
        final phase = 2.1 * d + 0.7 * h;
        _add((at * sampleRate).round(), (total * sampleRate).round(), (t) {
          var env = 1.0;
          if (t < overlap) {
            env = math.sin(math.pi / 2 * t / overlap);
          } else if (t > length) {
            env = math.cos(math.pi / 2 * (t - length) / overlap);
          }
          final tone = drift[d].$2 * math.sin(w * t + phase);
          return volume * levels[h] * env * env * tone;
        });
      }
    }
  }

  void addNoise(Noise noise) {
    for (var i = 0; i < samples.length; i++) {
      samples[i] += noise.next();
    }
  }

  /// Runs [process] round the loop twice and keeps the second time, so whatever
  /// it remembers at the end is what it remembered at the start.
  void _twice(double Function(double x) process) {
    final out = Float64List(samples.length);
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < samples.length; i++) {
        out[i] = process(samples[i]);
      }
    }
    samples = out;
  }

  /// Takes away 6 dB for each octave above [cutoff].
  void soften(double cutoff) {
    final a = 1 - math.exp(-2 * math.pi * cutoff / sampleRate);
    var y = 0.0;
    _twice((x) => y += a * (x - y));
  }

  /// Takes away rumble no phone can play.
  void removeRumble(double cutoff) {
    final a = 1 - math.exp(-2 * math.pi * cutoff / sampleRate);
    var y = 0.0;
    _twice((x) {
      y += a * (x - y);
      return x - y;
    });
  }

  /// A small, dull room: eight echoes that feed each other and lose their highs
  /// each time round.
  void addRoom({required double amount, required double seconds}) {
    const delaysMs = [31.3, 37.1, 41.9, 47.3, 53.9, 61.1, 67.7, 73.3];
    final lines = [
      for (final ms in delaysMs) Float64List((ms * sampleRate / 1000).round()),
    ];
    final gains = [
      for (final line in lines)
        math.pow(10, -3 * line.length / sampleRate / seconds).toDouble(),
    ];
    final at = List.filled(8, 0);
    final dull = Float64List(8);
    final damping = 1 - math.exp(-2 * math.pi * 1800 / sampleRate);
    _twice((x) {
      var sum = 0.0;
      var wet = 0.0;
      for (var i = 0; i < 8; i++) {
        dull[i] += damping * (lines[i][at[i]] - dull[i]);
        sum += dull[i];
        wet += i.isEven ? dull[i] : -dull[i];
      }
      for (var i = 0; i < 8; i++) {
        lines[i][at[i]] = x * 0.35 + gains[i] * (dull[i] - sum / 4);
        if (++at[i] == lines[i].length) at[i] = 0;
      }
      return x + amount * wet;
    });
  }

  void scale(double gain) {
    for (var i = 0; i < samples.length; i++) {
      samples[i] *= gain;
    }
  }
}

class Partial {
  const Partial(this.ratio, this.level, this.decay);
  final double ratio;
  final double level;

  /// Seconds to fall to about a third.
  final double decay;
}

/// A piano with felt between hammer and string: round, dark, no knock.
List<Partial> feltPiano(double frequency) {
  final ring = 2.8 * math.sqrt(262 / frequency);
  return [
    for (var k = 1; k <= 7; k++)
      Partial(
        k * math.sqrt(1 + 0.0003 * k * k),
        math.pow(k, -1.5) * math.exp(-(k - 1) * frequency / 1500),
        ring / (1 + 0.55 * (k - 1)),
      ),
  ];
}

/// A music box heard from across the room.
List<Partial> musicBox(double frequency) {
  final ring = 2.2 * math.sqrt(392 / frequency);
  return [
    Partial(0.5, 0.10, ring),
    Partial(1, 1, ring),
    Partial(2, 0.22, ring * 0.6),
    Partial(3.01, 0.07, ring * 0.35),
    Partial(5.4, 0.018, 0.12),
  ];
}
