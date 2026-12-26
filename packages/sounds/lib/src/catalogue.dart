import 'dart:math' as math;

/// One sound the Station can play over and over.
class Sound {
  const Sound({
    required this.id,
    required this.title,
    required this.length,
    required this.profileIds,
  });

  /// Stored and sent between phones: never change one that has shipped.
  final String id;

  final String title;

  /// One time round the loop. The file is exactly this long, to the sample.
  final Duration length;

  /// The `SubjectProfile.id`s this sound suits.
  final Set<String> profileIds;

  String get fileName => '$id.flac';

  /// The key to load it with from a Flutter asset bundle.
  String get assetKey => 'packages/lullacast_sounds/assets/$fileName';
}

const sounds = [
  Sound(
    id: 'brahms-lullaby',
    title: 'Brahms’ Lullaby',
    length: Duration(seconds: 102),
    profileIds: {'baby'},
  ),
  Sound(
    id: 'little-star',
    title: 'Little Star',
    length: Duration(milliseconds: 93600),
    profileIds: {'baby'},
  ),
  Sound(
    id: 'soft-hush',
    title: 'Soft Hush',
    length: Duration(seconds: 45),
    profileIds: {'baby', 'pet'},
  ),
  Sound(
    id: 'quiet-afternoon',
    title: 'Quiet Afternoon',
    length: Duration(milliseconds: 76800),
    profileIds: {'pet'},
  ),
];

/// Empty for a profile that has no sounds yet.
List<Sound> soundsForProfile(String profileId) => [
  for (final sound in sounds)
    if (sound.profileIds.contains(profileId)) sound,
];

/// How long a sound takes to reach full volume when it is started.
const fadeInLength = Duration(seconds: 6);

/// The volume, 0 to 1, for the player to set [sinceStart] after starting.
///
/// The fade is not in the files: a file that faded in would dip in volume every
/// time it came round again.
double fadeInVolume(Duration sinceStart) {
  final part = sinceStart.inMicroseconds / fadeInLength.inMicroseconds;
  if (part <= 0) return 0;
  if (part >= 1) return 1;
  return (1 - math.cos(math.pi * part)) / 2;
}
