import 'package:flutter/services.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../link/background.dart';
import '../link/station_session.dart';

class StationScreen extends StatefulWidget {
  const StationScreen({super.key, required this.profile});

  final SubjectProfile profile;

  @override
  State<StationScreen> createState() => _StationScreenState();
}

class _StationScreenState extends State<StationScreen>
    with WidgetsBindingObserver {
  late final _session = StationSession(widget.profile);
  bool _failed = false;
  bool _batteryRestricted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _start();
  }

  Future<void> _start() async {
    try {
      await _session.start();
    } catch (e) {
      debugPrint('Station did not start: $e');
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (!mounted || !_session.background) return;
    // Listening no longer depends on the screen, so let it go dark.
    WakelockPlus.disable();
    _checkBattery();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the battery settings, perhaps.
    if (state == AppLifecycleState.resumed && _session.background) {
      _checkBattery();
    }
  }

  Future<void> _checkBattery() async {
    final restricted = await Background.batteryRestricted;
    if (mounted) setState(() => _batteryRestricted = restricted);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    _session.dispose();
    super.dispose();
  }

  Future<void> _confirmStop() async {
    final stop = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Stop listening to your ${widget.profile.subject}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep listening'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Stop'),
          ),
        ],
      ),
    );
    if (stop == true && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _failed,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _confirmStop();
    },
    child: Scaffold(
      appBar: AppBar(title: Text('With your ${widget.profile.subject}')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _session,
          builder: (context, _) => Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: _content(context),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (_failed) {
      return const Text(
        'This phone cannot hear. Allow the microphone for Lullacast in '
        'Settings, then try again.',
        textAlign: TextAlign.center,
      );
    }
    final pairing = _session.pairing;
    if (pairing == null) return const CircularProgressIndicator();
    if (pairing.hosts.isEmpty) {
      return const Text(
        'This phone is not on Wi-Fi. Connect it, then start again.',
        textAlign: TextAlign.center,
      );
    }
    final names = _session.caregiverNames;
    return Column(
      children: [
        Text(
          names.isEmpty
              ? 'Scan this with your other phone'
              : 'Listening: ${names.join(', ')}',
          style: text.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(_session.cameraOn ? 'Camera is on' : 'Camera is off'),
        const SizedBox(height: 24),
        QrImageView(
          data: pairing.encode(),
          size: 260,
          backgroundColor: Colors.white,
        ),
        TextButton(
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: pairing.encode())),
          child: const Text('Copy code instead'),
        ),
        const SizedBox(height: 16),
        Text(widget.profile.stationHint, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text(
          _session.background
              ? 'You can turn this screen off. Listening continues.'
              : 'Keep this screen open. If you leave the app, listening may '
                    'stop.',
          style: text.bodySmall,
          textAlign: TextAlign.center,
        ),
        if (_batteryRestricted) ...[
          const SizedBox(height: 24),
          const Text(
            'To save battery, this phone may stop Lullacast during the night. '
            'To prevent that, find Lullacast in the list and turn battery '
            'optimisation off.',
            textAlign: TextAlign.center,
          ),
          const TextButton(
            onPressed: Background.openBatterySettings,
            child: Text('Open battery settings'),
          ),
        ],
      ],
    );
  }
}
