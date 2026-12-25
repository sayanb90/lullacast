import 'link_watchdog.dart';

enum AlarmReason { connection, microphone }

/// Decides when the Caregiver's phone rings.
///
/// Silencing lasts only for the failure being silenced. Once the link has been
/// live again, the next failure rings.
class AlarmPolicy {
  AlarmReason? _reason;
  bool _silenced = false;

  /// Why the silence cannot be trusted, or null if nothing is wrong.
  AlarmReason? get reason => _reason;
  bool get ringing => _reason != null && !_silenced;

  void update({
    required LinkHealth health,
    required bool micDead,
    required bool ended,
  }) {
    if (ended || health != LinkHealth.lost) {
      _reason = null;
    } else {
      _reason = micDead ? AlarmReason.microphone : AlarmReason.connection;
    }
    if (health == LinkHealth.live) _silenced = false;
  }

  void silence() {
    if (_reason != null) _silenced = true;
  }
}
