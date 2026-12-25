import 'package:flutter_test/flutter_test.dart';
import 'package:lullacast/main.dart';
import 'package:lullacast/screens/monitor_screen.dart';
import 'package:lullacast_core/lullacast_core.dart';
import 'package:lullacast_profiles/lullacast_profiles.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the toggle adapts the wording and the look', (tester) async {
    await tester.pumpWidget(const LullacastApp());
    Brightness brightness() =>
        Theme.of(tester.element(find.text('Lullacast'))).brightness;

    expect(find.text('Stay with your baby'), findsOneWidget);
    expect(brightness(), Brightness.dark);

    await tester.tap(find.text('Pet'));
    await tester.pumpAndSettle();
    expect(find.text('Stay with your pet'), findsOneWidget);
    expect(brightness(), Brightness.light);
  });

  Future<void> banner(
    WidgetTester tester,
    LinkHealth health, {
    bool ended = false,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LinkBanner(
          health: health,
          ended: ended,
          full: false,
          profile: babyProfile,
        ),
      ),
    ),
  );

  testWidgets('only a live link says it is listening', (tester) async {
    for (final health in LinkHealth.values) {
      await banner(tester, health);
      expect(
        find.text('Listening'),
        health == LinkHealth.live ? findsOneWidget : findsNothing,
        reason: health.name,
      );
    }
  });

  testWidgets('a lost link tells the parent to check', (tester) async {
    await banner(tester, LinkHealth.lost);
    expect(find.text(babyProfile.lostMessage), findsOneWidget);
  });

  testWidgets('stopping on purpose is not an alarm', (tester) async {
    await banner(tester, LinkHealth.lost, ended: true);
    expect(find.text(babyProfile.lostMessage), findsNothing);
  });

  testWidgets('a dying Station says how long it has and what to do', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: BatteryWarning(battery: 12))),
    );
    expect(find.textContaining('12% battery'), findsOneWidget);
    expect(find.textContaining('Plug it in'), findsOneWidget);
  });
}
