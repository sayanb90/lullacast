import 'dart:async';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../link/background.dart';
import '../link/caregiver_guard.dart';
import '../link/caregiver_session.dart';
import '../main.dart';
import 'battery_hint.dart';

class MonitorScreen extends StatefulWidget {
  const MonitorScreen({super.key, required this.pairing});

  final Pairing pairing;

  @override
  State<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorScreenState extends State<MonitorScreen> {
  late final _profile = profileById(widget.pairing.profileId);
  late final _session = CaregiverSession(
    widget.pairing,
    name: Platform.isIOS ? 'iPhone' : 'Android phone',
  );
  final _renderer = RTCVideoRenderer();
  late final _guard = CaregiverGuard(_session, _profile);
  bool _rendererReady = false;
  double? _alarmVolume;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _guard.addListener(_onChange);
    unawaited(_startGuard());
    unawaited(
      _renderer.initialize().then((_) {
        if (!mounted) return;
        _rendererReady = true;
        _onChange();
      }),
    );
  }

  Future<void> _startGuard() async {
    await _guard.start();
    final volume = await Background.alarmVolume;
    if (!mounted) return;
    _alarmVolume = volume;
    _onChange();
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _guard
      ..removeListener(_onChange)
      ..dispose();
    _session.dispose();
    _renderer.dispose();
    super.dispose();
  }

  void _onChange() {
    if (_rendererReady && _renderer.srcObject != _session.remote) {
      _renderer.srcObject = _session.remote;
    }
    // The screen may go dark, unless somebody is watching the picture.
    WakelockPlus.toggle(enable: !_guard.background || _session.wantsVideo);
    setState(() {});
  }

  Future<void> _talk(bool on) async {
    try {
      await _session.talk(on);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Allow the microphone in Settings to talk.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: themeFor(_profile),
    child: Builder(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text('Your ${_profile.subject}')),
        body: SafeArea(
          child: Column(
            children: [
              LinkBanner(
                health: _session.health,
                ended: _session.ended,
                full: _session.full,
                profile: _profile,
                reason: _guard.reason,
                onSilence: _guard.ringing ? _guard.silence : null,
              ),
              if (_session.status case StationStatus(
                batteryRunningOut: true,
                :final battery,
              ))
                BatteryWarning(battery: battery!),
              Expanded(child: _picture()),
              if (!_session.ended) _controls(context),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _picture() {
    if (!_session.wantsVideo) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Text('Sound only'),
              const SizedBox(height: 24),
              AlarmAdvice(
                background: _guard.background,
                volume: _alarmVolume,
                iPhone: Platform.isIOS,
              ),
              if (_guard.background) const BatteryHint(),
            ],
          ),
        ),
      );
    }
    if (_session.status?.cameraReady == false) {
      return const Center(
        child: Text('The other phone does not allow its camera.'),
      );
    }
    if (_session.status?.videoOn != true) {
      return const Center(child: Text('Waiting for the camera'));
    }
    return RTCVideoView(
      _renderer,
      mirror: _session.status?.frontCamera ?? false,
    );
  }

  Widget _controls(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _session.showVideo(!_session.wantsVideo),
                icon: Icon(
                  _session.wantsVideo ? Icons.videocam_off : Icons.videocam,
                ),
                label: Text(_session.wantsVideo ? 'Hide video' : 'Show video'),
              ),
              if (_session.wantsVideo) ...[
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  tooltip: 'Switch camera',
                  onPressed: _session.switchCamera,
                  icon: const Icon(Icons.cameraswitch),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            button: true,
            label: 'Hold to talk',
            child: Listener(
              onPointerDown: (_) => _talk(true),
              onPointerUp: (_) => _talk(false),
              onPointerCancel: (_) => _talk(false),
              child: Container(
                height: 72,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _session.onAir ? colors.tertiary : colors.primary,
                  borderRadius: BorderRadius.circular(36),
                ),
                child: ExcludeSemantics(
                  child: Text(
                    _session.onAir
                        ? 'Talking'
                        : _session.talking
                        ? 'Wait\u2026'
                        : 'Hold to talk',
                    style: TextStyle(
                      color: _session.onAir
                          ? colors.onTertiary
                          : colors.onPrimary,
                      fontSize: 18,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Says in words whether the silence can be trusted.
class LinkBanner extends StatelessWidget {
  const LinkBanner({
    super.key,
    required this.health,
    required this.ended,
    required this.full,
    required this.profile,
    this.reason,
    this.onSilence,
  });

  final LinkHealth health;
  final bool ended;
  final bool full;
  final SubjectProfile profile;
  final AlarmReason? reason;
  final VoidCallback? onSilence;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final alarming = health == LinkHealth.lost && !ended;
    final message = switch (health) {
      _ when ended => 'The other phone stopped listening.',
      _ when full => 'Three phones are already connected. Close one to join.',
      LinkHealth.connecting => 'Connecting',
      LinkHealth.live => 'Listening',
      LinkHealth.unsteady => 'The connection is unsteady',
      LinkHealth.lost => [
        profile.lostMessage,
        if (reason case final reason?) CaregiverGuard.explain(reason),
      ].join('\n'),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: alarming ? colors.error : colors.surfaceContainerHigh,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: alarming ? colors.onError : colors.onSurface,
                  fontSize: 16,
                ),
              ),
            ),
            if (onSilence != null)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: colors.onError),
                onPressed: onSilence,
                child: const Text('Silence'),
              ),
          ],
        ),
      ),
    );
  }
}

class BatteryWarning extends StatelessWidget {
  const BatteryWarning({super.key, required this.battery});

  final int battery;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        color: colors.errorContainer,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Text(
          'The other phone has $battery% battery and is not charging. '
          'Plug it in.',
          style: TextStyle(color: colors.onErrorContainer, fontSize: 16),
        ),
      ),
    );
  }
}

/// Says when the alarm can be heard, and when it cannot.
class AlarmAdvice extends StatelessWidget {
  const AlarmAdvice({
    super.key,
    required this.background,
    required this.volume,
    required this.iPhone,
  });

  final bool background;

  /// From 0 to 1, or null if unknown.
  final double? volume;
  final bool iPhone;

  @override
  Widget build(BuildContext context) {
    final lines = [
      background
          ? 'You can lock this phone. An alarm sounds if the other phone can '
                'no longer be heard.'
          : 'Keep this screen open, or the alarm may not sound.',
      if (iPhone) ...[
        'The alarm sounds on silent too. But swiping Lullacast away stops it, '
            'and the notice you then get is quiet on silent.',
      ] else
        'The alarm sounds on silent too, but not if Do Not Disturb blocks '
            'alarms.',
      if (volume case final volume? when volume < 0.4)
        iPhone
            ? 'The volume is low. Turn it up to hear the alarm.'
            : 'The alarm volume is low. Turn it up in your sound settings.',
    ];
    return Column(
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(line, textAlign: TextAlign.center),
          ),
      ],
    );
  }
}
