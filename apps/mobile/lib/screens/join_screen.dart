import 'package:lullacast_core/lullacast_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'monitor_screen.dart';

class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key});

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  bool _joining = false;
  String? _problem;

  void _join(String code) {
    if (_joining) return;
    try {
      final pairing = Pairing.parse(code);
      _joining = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => MonitorScreen(pairing: pairing),
        ),
      );
    } on FormatException catch (e) {
      if (_problem != e.message) setState(() => _problem = e.message);
    }
  }

  Future<void> _paste() async {
    final code = await showDialog<String>(
      context: context,
      builder: (context) {
        var typed = '';
        return AlertDialog(
          title: const Text('Paste the code'),
          content: TextField(autofocus: true, onChanged: (v) => typed = v),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, typed),
              child: const Text('Connect'),
            ),
          ],
        );
      },
    );
    if (code != null && code.isNotEmpty && mounted) _join(code);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan the other phone')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              onDetect: (capture) {
                final code = capture.barcodes.firstOrNull?.rawValue;
                if (code != null) _join(code);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  _problem ??
                      'On the other phone, tap "Stay with your baby" or "Stay '
                          'with your pet". Then scan the code it shows.',
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: _paste,
                  child: const Text('Paste a code instead'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
