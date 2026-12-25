import 'dart:math';

import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:test/test.dart';

double _luminance(int color) {
  double channel(int shift) {
    final c = ((color >> shift) & 0xFF) / 255;
    return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

double _contrast(int a, int b) {
  final la = _luminance(a) + 0.05, lb = _luminance(b) + 0.05;
  return max(la, lb) / min(la, lb);
}

void main() {
  for (final profile in subjectProfiles) {
    final c = profile.colors;

    test('${profile.id}: words can be read (WCAG AA)', () {
      final pairs = {
        'page': (c.text, c.background),
        'listening': (c.text, c.banner),
        'text button': (c.control, c.background),
        'text button in a dialog': (c.control, c.banner),
        'main button': (c.onControl, c.control),
        'quiet button': (c.onQuiet, c.quiet),
        'talking': (c.onTalking, c.talking),
        'alarm': (c.onAlarm, c.alarm),
        'warning': (c.onWarning, c.warning),
      };
      pairs.forEach((name, pair) {
        expect(
          _contrast(pair.$1, pair.$2),
          greaterThanOrEqualTo(4.5),
          reason: name,
        );
      });
    });

    test('${profile.id}: controls can be seen (WCAG AA)', () {
      for (final color in [c.control, c.talking, c.outline]) {
        expect(_contrast(color, c.background), greaterThanOrEqualTo(3));
      }
    });

    // Lightness, unlike hue, is seen with every kind of colour blindness.
    test('${profile.id}: the alarm differs in lightness, not only in hue', () {
      expect(_contrast(c.alarm, c.banner), greaterThanOrEqualTo(3));
      expect(_contrast(c.alarm, c.background), greaterThanOrEqualTo(3));
      expect(_contrast(c.alarm, c.warning), greaterThanOrEqualTo(3));
    });
  }
}
