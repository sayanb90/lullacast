/// Notices a microphone that is "on" but delivering nothing.
///
/// A phone can silence an app's microphone without telling it (another app
/// takes it, or the system restricts it), and the stream then carries perfect
/// digital silence. A real room always has some noise, so the total audio
/// energy WebRTC reports must keep growing.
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
