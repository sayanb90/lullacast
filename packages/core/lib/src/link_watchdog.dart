enum LinkHealth { connecting, live, unsteady, lost }

/// Decides whether the Caregiver can trust the silence.
///
/// The worst failure is a dead Station that looks like a sleeping baby. So the
/// link counts as live only while BOTH are recent: a heartbeat saying the
/// microphone hears something, and new audio actually arriving.
class LinkWatchdog {
  LinkWatchdog({
    DateTime Function()? now,
    this.unsteadyAfter = const Duration(seconds: 10),
    this.lostAfter = const Duration(seconds: 30),
  }) : _now = now ?? DateTime.now {
    _startedAt = _now();
  }

  final DateTime Function() _now;
  final Duration unsteadyAfter;
  final Duration lostAfter;

  late DateTime _startedAt;
  DateTime? _heartbeatAt;
  DateTime? _audioAt;
  int _audioPackets = 0;
  bool _micDead = false;

  void heartbeat({required bool micHearing}) {
    _heartbeatAt = _now();
    _micDead = !micHearing;
  }

  /// [total] is the running count of audio packets received. It restarts after
  /// a reconnect, so any change to a non-zero count is progress.
  void audioPackets(int total) {
    if (total > 0 && total != _audioPackets) _audioAt = _now();
    _audioPackets = total;
  }

  LinkHealth get health {
    // The Station already waited before saying so. Waiting again only delays
    // the alarm.
    if (_micDead) return LinkHealth.lost;
    final heartbeatAt = _heartbeatAt;
    final audioAt = _audioAt;
    if (heartbeatAt == null || audioAt == null) {
      return _now().difference(_startedAt) >= lostAfter
          ? LinkHealth.lost
          : LinkHealth.connecting;
    }
    final oldest = heartbeatAt.isBefore(audioAt) ? heartbeatAt : audioAt;
    final silentFor = _now().difference(oldest);
    if (silentFor >= lostAfter) return LinkHealth.lost;
    if (silentFor >= unsteadyAfter) return LinkHealth.unsteady;
    return LinkHealth.live;
  }
}
