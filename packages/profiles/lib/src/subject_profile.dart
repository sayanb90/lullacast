/// Everything that differs between watching a baby and watching a pet.
///
/// The rest of the app never asks which one it is. To support a new audience,
/// add a profile to [subjectProfiles].
class SubjectProfile {
  const SubjectProfile({
    required this.id,
    required this.label,
    required this.subject,
    required this.stationHint,
    required this.lostMessage,
    required this.dark,
    required this.colors,
  });

  /// Stored and sent between phones: never change one that has shipped.
  final String id;

  /// The sign-up toggle.
  final String label;

  /// Fits after "your": "your baby".
  final String subject;
  final String stationHint;
  final String lostMessage;
  final bool dark;
  final ProfileColors colors;
}

/// The look of one profile, as 0xAARRGGBB.
///
/// Drawn in `design/palettes.json`, and written here by `design/export.js`.
/// Every `on` colour is for words on top of the colour it is named after.
class ProfileColors {
  const ProfileColors({
    required this.background,
    required this.banner,
    required this.text,
    required this.outline,
    required this.control,
    required this.onControl,
    required this.quiet,
    required this.onQuiet,
    required this.talking,
    required this.onTalking,
    required this.alarm,
    required this.onAlarm,
    required this.warning,
    required this.onWarning,
  });

  final int background;

  /// Behind "Listening". Must look nothing like [alarm].
  final int banner;
  final int text;
  final int outline;

  /// The main button, and "Hold to talk" while it is not held.
  final int control;
  final int onControl;

  /// Buttons that matter less.
  final int quiet;
  final int onQuiet;

  /// "Hold to talk" while it is held. Must look nothing like [control].
  final int talking;
  final int onTalking;

  /// We can no longer hear them. Nothing else may use it.
  final int alarm;
  final int onAlarm;

  /// Something needs doing soon, such as plugging a phone in.
  final int warning;
  final int onWarning;
}

const babyProfile = SubjectProfile(
  id: 'baby',
  label: 'Baby',
  subject: 'baby',
  stationHint:
      'Plug it in, keep it out of reach and at least a metre from the cot, '
      'with the cable tucked away.',
  lostMessage: 'We can no longer hear your baby. Please check on them.',
  dark: true,
  colors: ProfileColors(
    background: 0xFF0F1522,
    banner: 0xFF232C40,
    text: 0xFFE9E4DA,
    outline: 0xFF8A94AB,
    control: 0xFFEBD9BC,
    onControl: 0xFF2B2010,
    quiet: 0xFF35415C,
    onQuiet: 0xFFE6E9F2,
    talking: 0xFF8CCBEA,
    onTalking: 0xFF06293A,
    alarm: 0xFFFF6B40,
    onAlarm: 0xFF240700,
    warning: 0xFF5A2A1C,
    onWarning: 0xFFFFE0D4,
  ),
);

const petProfile = SubjectProfile(
  id: 'pet',
  label: 'Pet',
  subject: 'pet',
  stationHint:
      'Plug it in and place it above nose height, with the cable where it '
      'cannot be chewed.',
  lostMessage: 'We can no longer hear your pet.',
  dark: false,
  colors: ProfileColors(
    background: 0xFFF5F6F1,
    banner: 0xFFDFE6DE,
    text: 0xFF1B211E,
    outline: 0xFF66716C,
    control: 0xFF12504A,
    onControl: 0xFFFFFFFF,
    quiet: 0xFFCFE0DA,
    onQuiet: 0xFF12312D,
    talking: 0xFF2A66CF,
    onTalking: 0xFFFFFFFF,
    alarm: 0xFFB3200E,
    onAlarm: 0xFFFFFFFF,
    warning: 0xFFFFD9A8,
    onWarning: 0xFF3D2200,
  ),
);

const subjectProfiles = [babyProfile, petProfile];

/// Falls back to the first profile, because a newer app on the other phone may
/// send one this version does not know.
SubjectProfile profileById(String id) => subjectProfiles.firstWhere(
  (p) => p.id == id,
  orElse: () => subjectProfiles.first,
);
