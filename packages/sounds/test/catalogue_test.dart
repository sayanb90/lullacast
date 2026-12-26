import 'dart:io';

import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:lullacast_sounds/lullacast_sounds.dart';
import 'package:test/test.dart';

void main() {
  test('every sound has its own id, a title and a profile that exists', () {
    expect({for (final s in sounds) s.id}, hasLength(sounds.length));
    final profiles = {for (final p in subjectProfiles) p.id};
    for (final sound in sounds) {
      expect(sound.title, isNotEmpty);
      expect(sound.profileIds, isNotEmpty, reason: sound.id);
      expect(profiles, containsAll(sound.profileIds), reason: sound.id);
    }
  });

  test('the catalogue and the files that ship are the same list', () {
    expect(
      {for (final f in Directory('assets').listSync()) f.uri.pathSegments.last},
      {for (final s in sounds) s.fileName},
    );
  });

  test('each profile is offered its own sounds', () {
    List<String> ids(String profile) => [
      for (final s in soundsForProfile(profile)) s.id,
    ];
    expect(ids('baby'), ['brahms-lullaby', 'little-star', 'soft-hush']);
    expect(ids('pet'), ['soft-hush', 'quiet-afternoon']);
    expect(ids('a profile from a newer app'), isEmpty);
  });

  test('a sound fades in from nothing to full, never turning back', () {
    expect(fadeInVolume(Duration.zero), 0);
    expect(fadeInVolume(fadeInLength), 1);
    expect(fadeInVolume(fadeInLength * 2), 1);
    var before = 0.0;
    for (var ms = 0; ms <= fadeInLength.inMilliseconds; ms += 50) {
      final volume = fadeInVolume(Duration(milliseconds: ms));
      expect(volume, inInclusiveRange(before, before + 0.02));
      before = volume;
    }
  });
}
