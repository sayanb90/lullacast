import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../link/night_logs.dart';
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
                  const _ShareNightLog(),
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

/// For testers: hands over the log of the latest night. It holds times and
/// states only.
class _ShareNightLog extends StatelessWidget {
  const _ShareNightLog();

  Future<void> _share() async {
    final log = await NightLogs.latest;
    if (log == null) return;
    await SharePlus.instance.share(ShareParams(files: [XFile(log.path)]));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: NightLogs.latest,
    builder: (context, latest) => latest.data == null
        ? const SizedBox.shrink()
        : TextButton(
            onPressed: _share,
            child: const Text('Share the last night log'),
          ),
  );
}
