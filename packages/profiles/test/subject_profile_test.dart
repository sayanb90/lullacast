import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:test/test.dart';

void main() {
  test('ids are unique and stable', () {
    expect(subjectProfiles.map((p) => p.id), ['baby', 'pet']);
  });

  test('an unknown profile falls back instead of failing', () {
    expect(profileById('pet'), petProfile);
    expect(profileById('iguana'), babyProfile);
  });
}
