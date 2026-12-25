/// Notices a microphone that is "on" but delivering nothing.
///
/// A phone can silence an app's microphone without telling it, because another
/// app takes it or the system restricts it. The recording then goes on, full of
/// perfect silence.
///
/// Prefer a [MicReading], taken before any processing. This falls back on the
/// total energy WebRTC reports: a real room always has some noise, so it must
/// keep growing. That is weaker, because WebRTC's echo canceller can add faint
/// noise of its own and so hide a dead microphone.
class MicMonitor {
  MicMonitor({
    DateTime Function()? now,
    this.deadAfter = const Duration(seconds: 10),
  }) : _now = now ?? DateTime.now {
    _grewAt = _now();
  }

  final DateTime Function() _now;
  final Duration deadAfter;
  late DateTime _grewAt;
  double _energy = 0;

  void energy(double total) {
    if (total != _energy) _grewAt = _now();
    _energy = total;
  }

  bool get hearing => _now().difference(_grewAt) < deadAfter;
}

/// What the microphone itself has been delivering.
class MicReading {
  const MicReading({
    required this.sinceBuffer,
    required this.sinceSound,
    required this.silenced,
  });

  /// Since anything arrived at all.
  final Duration sinceBuffer;

  /// Since anything but perfect silence arrived.
  final Duration sinceSound;

  /// The phone's system says that it is silencing a recording, though perhaps
  /// another app's.
  final bool silenced;

  bool get hearing {
    if (sinceBuffer >= const Duration(seconds: 10)) return false;
    // Some phones turn a very quiet room into perfect silence, so without the
    // system's word for it, wait longer before waking anybody.
    return sinceSound < Duration(seconds: silenced ? 5 : 60);
  }

  @override
  String toString() =>
      'sinceBuffer=${sinceBuffer.inMilliseconds}ms '
      'sinceSound=${sinceSound.inMilliseconds}ms silenced=$silenced';
}
