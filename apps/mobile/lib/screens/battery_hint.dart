import 'package:material_ui/material_ui.dart';

import '../link/background.dart';

/// Shown while the phone may still stop the app to save battery.
class BatteryHint extends StatefulWidget {
  const BatteryHint({super.key});

  @override
  State<BatteryHint> createState() => _BatteryHintState();
}

class _BatteryHintState extends State<BatteryHint> with WidgetsBindingObserver {
  bool _restricted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the battery settings, perhaps.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final restricted = await Background.batteryRestricted;
    if (mounted) setState(() => _restricted = restricted);
  }

  @override
  Widget build(BuildContext context) {
    if (!_restricted) return const SizedBox.shrink();
    return const Column(
      children: [
        SizedBox(height: 24),
        Text(
          'To save battery, this phone may stop Lullacast during the night. '
          'To prevent that, find Lullacast in the list and turn battery '
          'optimisation off.',
          textAlign: TextAlign.center,
        ),
        TextButton(
          onPressed: Background.openBatterySettings,
          child: Text('Open battery settings'),
        ),
      ],
    );
  }
}
