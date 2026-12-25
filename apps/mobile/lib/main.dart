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

ThemeData themeFor(SubjectProfile profile) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: Color(profile.seedColor),
    brightness: profile.dark ? Brightness.dark : Brightness.light,
  ),
);
