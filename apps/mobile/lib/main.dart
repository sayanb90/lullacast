import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/start_screen.dart';

void main() => runApp(const LullacastApp());

class LullacastApp extends StatefulWidget {
  const LullacastApp({super.key});

  @override
  State<LullacastApp> createState() => _LullacastAppState();
}

class _LullacastAppState extends State<LullacastApp> {
  SubjectProfile _profile = subjectProfiles.first;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Lullacast',
    theme: themeFor(_profile),
    home: StartScreen(
      profile: _profile,
      onProfile: (p) => setState(() => _profile = p),
    ),
  );
}

ThemeData themeFor(SubjectProfile profile) {
  final c = profile.colors;
  return ThemeData(
    colorScheme: ColorScheme.fromSeed(
      // Only for the few roles that are not named below.
      seedColor: Color(c.control),
      brightness: profile.dark ? Brightness.dark : Brightness.light,
      surface: Color(c.background),
      onSurface: Color(c.text),
      surfaceContainerHigh: Color(c.banner),
      outline: Color(c.outline),
      primary: Color(c.control),
      onPrimary: Color(c.onControl),
      secondaryContainer: Color(c.quiet),
      onSecondaryContainer: Color(c.onQuiet),
      tertiary: Color(c.talking),
      onTertiary: Color(c.onTalking),
      error: Color(c.alarm),
      onError: Color(c.onAlarm),
      errorContainer: Color(c.warning),
      onErrorContainer: Color(c.onWarning),
    ),
  );
}
