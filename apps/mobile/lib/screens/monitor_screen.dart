import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../link/caregiver_session.dart';
import '../main.dart';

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
  final _alarm = AudioPlayer();
  bool _rendererReady = false;
  bool _alarming = false;
  bool _silenced = false;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable();
    _session.addListener(_onSession);
    unawaited(
      _renderer.initialize().then((_) {
        if (!mounted) return;
        _rendererReady = true;
        _onSession();
      }),
    );
  }

  @override
  void dispose() {
    WakelockPlus.disable();
    _session
      ..removeListener(_onSession)
      ..dispose();
    _alarm.dispose();
    _renderer.dispose();
    super.dispose();
  }

  void _onSession() {
    if (_rendererReady && _renderer.srcObject != _session.remote) {
      _renderer.srcObject = _session.remote;
    }
    final lost = _session.health == LinkHealth.lost && !_session.ended;
    if (!lost) _silenced = false;
    _ring(lost && !_silenced);
    setState(() {});
  }

  void _ring(bool on) {
    if (on == _alarming) return;
    _alarming = on;
    if (on) {
      unawaited(_alarm.setReleaseMode(ReleaseMode.loop));
      unawaited(_alarm.play(AssetSource('alarm.wav'), volume: 1));
    } else {
      unawaited(_alarm.stop());
    }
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
                onSilence: _alarming
                    ? () {
                        _silenced = true;
                        _ring(false);
                        setState(() {});
                      }
                    : null,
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
      return const Center(child: Text('Sound only'));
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
                  color: _session.talking ? colors.tertiary : colors.primary,
                  borderRadius: BorderRadius.circular(36),
                ),
                child: ExcludeSemantics(
                  child: Text(
                    _session.talking ? 'Talking' : 'Hold to talk',
                    style: TextStyle(
                      color: _session.talking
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
    this.onSilence,
  });

  final LinkHealth health;
  final bool ended;
  final bool full;
  final SubjectProfile profile;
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
      LinkHealth.lost => profile.lostMessage,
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
