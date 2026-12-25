import 'package:lullacast_core/lullacast_core.dart';
import 'package:test/test.dart';

void main() {
  late AlarmPolicy alarm;
  void link(LinkHealth health, {bool micDead = false, bool ended = false}) =>
      alarm.update(health: health, micDead: micDead, ended: ended);

  setUp(() => alarm = AlarmPolicy());

  test('rings only when the link is lost', () {
    for (final health in LinkHealth.values) {
      link(health);
      expect(alarm.ringing, health == LinkHealth.lost, reason: health.name);
    }
  });

  test('says why', () {
    link(LinkHealth.lost);
    expect(alarm.reason, AlarmReason.connection);
    link(LinkHealth.lost, micDead: true);
    expect(alarm.reason, AlarmReason.microphone);
  });

  test('stays silenced through the same failure', () {
    link(LinkHealth.lost);
    alarm.silence();
    expect(alarm.ringing, isFalse);
    expect(alarm.reason, isNotNull, reason: 'still wrong, only quiet');
    link(LinkHealth.unsteady);
    link(LinkHealth.lost);
    expect(alarm.ringing, isFalse, reason: 'it never recovered');
  });

  test('rings again for a new failure', () {
    link(LinkHealth.lost);
    alarm.silence();
    link(LinkHealth.live);
    link(LinkHealth.lost);
    expect(alarm.ringing, isTrue);
  });

  test('silencing while all is well does not mute the next alarm', () {
    link(LinkHealth.live);
    alarm.silence();
    link(LinkHealth.lost);
    expect(alarm.ringing, isTrue);
  });

  test('a Station stopped on purpose never rings', () {
    link(LinkHealth.lost, ended: true);
    expect(alarm.ringing, isFalse);
  });
}
