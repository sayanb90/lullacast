import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';

import 'join_screen.dart';
import 'station_screen.dart';

class StartScreen extends StatelessWidget {
  const StartScreen({
    super.key,
    required this.profile,
    required this.onProfile,
  });

  final SubjectProfile profile;
  final ValueChanged<SubjectProfile> onProfile;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    void open(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Lullacast', style: text.displaySmall),
                  const SizedBox(height: 32),
                  Text('Who are we listening for?', style: text.titleMedium),
                  const SizedBox(height: 12),
                  SegmentedButton<SubjectProfile>(
                    segments: [
                      for (final p in subjectProfiles)
                        ButtonSegment(value: p, label: Text(p.label)),
                    ],
                    selected: {profile},
                    onSelectionChanged: (s) => onProfile(s.first),
                  ),
                  const SizedBox(height: 32),
                  Text('This phone will', style: text.titleMedium),
                  const SizedBox(height: 12),
                  FilledButton(
                    style: _tall,
                    onPressed: () => open(StationScreen(profile: profile)),
                    child: Text('Stay with your ${profile.subject}'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    style: _tall,
                    onPressed: () => open(const JoinScreen()),
                    child: const Text('Stay with me'),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Both phones need to be on the same Wi-Fi.',
                    style: text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _tall = ButtonStyle(
  minimumSize: WidgetStatePropertyAll(Size.fromHeight(64)),
);
