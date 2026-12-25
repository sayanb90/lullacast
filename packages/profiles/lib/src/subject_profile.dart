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
    required this.seedColor,
    required this.dark,
  });

  /// Stored and sent between phones: never change one that has shipped.
  final String id;

  /// The sign-up toggle.
  final String label;

  /// Fits after "your": "your baby".
  final String subject;
  final String stationHint;
  final String lostMessage;
  final int seedColor;
  final bool dark;
}

const babyProfile = SubjectProfile(
  id: 'baby',
  label: 'Baby',
  subject: 'baby',
  stationHint:
      'Plug it in, keep it out of reach and at least a metre from the cot, '
      'with the cable tucked away.',
  lostMessage: 'We can no longer hear your baby. Please check on them.',
  seedColor: 0xFF7C83DB,
  dark: true,
);

const petProfile = SubjectProfile(
  id: 'pet',
  label: 'Pet',
  subject: 'pet',
  stationHint:
      'Plug it in and place it above nose height, with the cable where it '
      'cannot be chewed.',
  lostMessage: 'We can no longer hear your pet.',
  seedColor: 0xFFE8833A,
  dark: false,
);

const subjectProfiles = [babyProfile, petProfile];

/// Falls back to the first profile, because a newer app on the other phone may
/// send one this version does not know.
SubjectProfile profileById(String id) => subjectProfiles.firstWhere(
  (p) => p.id == id,
  orElse: () => subjectProfiles.first,
);
