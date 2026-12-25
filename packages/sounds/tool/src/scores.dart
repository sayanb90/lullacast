import 'dart:math' as math;

import 'synth.dart';

/// Everything here is written by us except the two melodies, which are in the
/// public domain. README.md says where each comes from and why it is free.

const _steps = {'c': 0, 'd': 2, 'e': 4, 'f': 5, 'g': 7, 'a': 9, 'b': 11};

/// 'eb4' is the E flat above middle C.
double pitch(String name) {
  var note = _steps[name[0]]! + 12 * (int.parse(name[name.length - 1]) + 1);
  if (name.contains('b', 1)) note--;
  if (name.contains('#')) note++;
  return 440 * math.pow(2, (note - 69) / 12).toDouble();
}

/// 'g4:0.5' is a note and its length in beats; 'r' is a rest.
List<(String, double)> _notes(String text) => [
  for (final word in text.trim().split(RegExp(r'[\s|]+')))
    (word.split(':')[0], double.parse(word.split(':')[1])),
];

/// Johannes Brahms, Wiegenlied, Op. 49 No. 4 (1868): the voice part in its
/// original key, without its two grace notes. 48 beats, pickup first.
const brahmsMelody = '''
  g4:0.5 g4:0.5 | bb4:1.5 g4:0.5 g4:1 | bb4:1 r:1 g4:0.5 bb4:0.5
  | eb5:1 d5:1.5 c5:0.5 | c5:1 bb4:1 f4:0.5 g4:0.5
  | ab4:1 f4:1 f4:0.5 g4:0.5 | ab4:1 r:1 f4:0.5 ab4:0.5
  | d5:0.5 c5:0.5 bb4:1 d5:1 | eb5:1 r:1 eb4:0.5 eb4:0.5
  | eb5:2 c5:0.5 ab4:0.5 | bb4:2 g4:0.5 eb4:0.5
  | ab4:1 bb4:1 c5:1 | bb4:2 eb4:0.5 eb4:0.5
  | eb5:2 c5:0.5 ab4:0.5 | bb4:2 g4:0.5 eb4:0.5
  | ab4:1 g4:1 f4:1 | eb4:2''';

/// "Ah! vous dirai-je, maman" (anonymous, printed 1761), moved from C to G.
/// 48 beats.
const starMelody = '''
  g4:1 g4:1 d5:1 d5:1 | e5:1 e5:1 d5:2 | c5:1 c5:1 b4:1 b4:1 | a4:1 a4:1 g4:2
  | d5:1 d5:1 c5:1 c5:1 | b4:1 b4:1 a4:2
  | d5:1 d5:1 c5:1 c5:1 | b4:1 b4:1 a4:2
  | g4:1 g4:1 d5:1 d5:1 | e5:1 e5:1 d5:2 | c5:1 c5:1 b4:1 b4:1 | a4:1 a4:1 g4:2
''';

/// Turns beats into seconds, leaning back a little where phrases meet, and
/// never putting two notes down exactly as a machine would.
class _Player {
  _Player(this.loop, this.beat, this.phrase, int seed, this.voice, this.attack)
    : _hand = Noise(seed);

  final Loop loop;
  final double beat;
  final double phrase;
  final double attack;
  final List<Partial> Function(double frequency) voice;
  final Noise _hand;

  double _seconds(double beats) =>
      beat *
      (beats +
          0.05 *
              phrase /
              (2 * math.pi) *
              math.sin(2 * math.pi * beats / phrase));

  void play(String name, double at, double beats, double volume) {
    final f = pitch(name);
    loop.ring(
      at: _seconds(at) + 0.02 + 0.010 * _hand.next(),
      frequency: f,
      hold: beats * beat,
      // The ear hears high notes as louder, so they are touched more lightly.
      volume: volume * math.pow(392 / f, 0.35) * (1 + 0.08 * _hand.next()),
      partials: voice(f),
      attack: attack,
    );
  }

  /// Plays [text] from beat [at], louder in the middle of each phrase.
  void melody(String text, double at, double volume) {
    var b = at;
    for (final (name, beats) in _notes(text)) {
      if (name != 'r') {
        final arch = math.sin(math.pi * ((b - at) % phrase) / phrase);
        // Notes are left to ring into the next one, as with a held pedal.
        play(name, b, beats + 0.25, volume * (0.78 + 0.22 * arch));
      }
      b += beats;
    }
  }
}

Loop brahmsLullaby() {
  final loop = Loop(102);
  // Two verses of 51 beats: a bar alone, then the tune.
  final hand = _Player(loop, 1, 12.75, 4904, feltPiano, 0.014);
  const chords = {
    'I': ['eb3', 'bb3', 'g3'],
    'IV': ['ab3', 'eb4', 'c4'],
    'V': ['d3', 'bb3', 'ab3'],
    'i': ['g3', 'eb4', 'bb3'],
  };
  const bars = [
    'I', 'I', 'I', 'i', 'V', 'V', 'V', 'V', 'I', //
    'IV', 'i', 'V', 'I', 'IV', 'i', 'V', 'I',
  ];
  for (var verse = 0; verse < 2; verse++) {
    final from = 51.0 * verse;
    hand.melody(brahmsMelody, from + 2, 1);
    for (var bar = 0; bar < bars.length; bar++) {
      final b = from + 3 * bar;
      final [low, middle, high] = chords[bars[bar]]!;
      hand.play(low, b, 3, 0.42);
      // The second verse has less under it, for a child nearly asleep.
      if (verse == 0 || bar.isEven) hand.play(middle, b + 1, 2, 0.22);
      if (verse == 0) hand.play(high, b + 2, 1.2, 0.18);
    }
  }
  return loop
    ..addRoom(amount: 0.30, seconds: 1.8)
    ..soften(3200)
    ..removeRumble(60);
}

Loop littleStar() {
  final loop = Loop(93.6);
  // Two verses of 52 beats: the tune, then a bar to breathe.
  final hand = _Player(loop, 0.9, 13, 1761, musicBox, 0.007);
  const chords = {
    'G': ['g3', 'd4', 'b3'],
    'C': ['c4', 'g4', 'e4'],
    'D': ['d4', 'a4', 'f#4'],
    'B': ['b3', 'g4', 'd4'],
  };
  // One chord for every two beats.
  const halves =
      'G B C G C G D G G D G D G D G D G B C G C G D G G G'; // 26 = 52 beats
  final names = halves.split(' ');
  for (var verse = 0; verse < 2; verse++) {
    final from = 52.0 * verse;
    hand.melody(starMelody, from, 1);
    for (var i = 0; i < names.length; i++) {
      final b = from + 2 * i;
      final [low, middle, high] = chords[names[i]]!;
      final last = i == names.length - 1;
      hand.play(low, b, 2.2, last ? 0.2 : 0.34);
      if (last) continue;
      // The second verse rocks between two notes instead of one.
      hand.play(middle, b + 1, 1.2, 0.15);
      if (verse == 1) hand.play(high, b + 1.5, 0.8, 0.12);
    }
  }
  return loop
    ..addRoom(amount: 0.34, seconds: 2.0)
    ..soften(3600)
    ..removeRumble(60);
}

/// Steady and dull, like rain on a roof heard from indoors.
Loop softHush() => Loop(45)
  ..addNoise(Noise(396))
  ..soften(350)
  ..soften(2200)
  ..soften(5000)
  ..removeRumble(70);

/// Our own piece: eight slow chords that melt into each other, and a few felt
/// piano notes far apart.
Loop quietAfternoon() {
  final loop = Loop(76.8);
  final hand = _Player(loop, 1.2, 16, 77, feltPiano, 0.02);
  const chords = [
    ['g3', 'd4', 'a4', 'b4'],
    ['e3', 'b3', 'g4', 'd5'],
    ['c4', 'g4', 'b4', 'd5'],
    ['d4', 'a4', 'b4', 'f#4'],
    ['g3', 'd4', 'g4', 'b4'],
    ['c4', 'e4', 'g4', 'b4'],
    ['a3', 'e4', 'g4', 'c5'],
    ['d4', 'g4', 'a4', 'c5'],
  ];
  const tune = '''
    r:1 d5:3 b4:4 | r:2 a4:2 g4:4 | r:1 e5:3 d5:4 | r:3 a4:5
    | r:1 b4:2 d5:5 | r:2 e5:2 b4:4 | r:1 c5:3 a4:4 | r:2 g4:2 a4:4''';
  for (var i = 0; i < chords.length; i++) {
    for (final name in chords[i]) {
      loop.swell(
        at: 9.6 * i - 1.8,
        frequency: pitch(name),
        length: 9.6,
        overlap: 3.6,
        volume: 0.12,
      );
    }
  }
  hand.melody(tune, 0, 0.34);
  return loop
    ..addRoom(amount: 0.12, seconds: 2.0)
    ..soften(2200)
    ..removeRumble(60);
}

/// By catalogue id.
final Map<String, Loop Function()> scores = {
  'brahms-lullaby': brahmsLullaby,
  'little-star': littleStar,
  'soft-hush': softHush,
  'quiet-afternoon': quietAfternoon,
};
