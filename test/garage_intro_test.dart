import 'package:buymour2/garage_intro.dart';
import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final intro = find.byKey(const Key('garage-intro'));

  Widget app({VoidCallback? onTap}) => MaterialApp(
    builder: (context, child) => GarageIntro(child: child!),
    home: Scaffold(
      body: Center(
        child: ElevatedButton(
          onPressed: onTap ?? () {},
          child: const Text('Sales'),
        ),
      ),
    ),
  );

  testWidgets('the app builds underneath while the door opens', (tester) async {
    await tester.pumpWidget(app());

    expect(intro, findsOneWidget);
    // Sales is already built (and loading) behind the garage.
    expect(find.text('Sales'), findsOneWidget);
  });

  testWidgets('the garage holds, opens, zooms, and clears in 2 seconds', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    double introOpacity() => tester
        .widget<Opacity>(
          find.descendant(of: intro, matching: find.byType(Opacity)).first,
        )
        .opacity;

    // Still fully covering while the door opens and the view zooms in.
    await tester.pump(const Duration(milliseconds: 500));
    expect(introOpacity(), 1);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(introOpacity(), 1);

    // The app pops in during the last moment.
    await tester.pump(const Duration(milliseconds: 250));
    expect(introOpacity(), lessThan(1));

    // The clock starts on the first frame, so allow one frame past 2 seconds.
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 17));
    expect(intro, findsNothing);
  });

  test('the interior matches the app background in each mode', () {
    for (final brightness in Brightness.values) {
      expect(
        garageInteriorFor(brightness),
        buymourTheme(brightness).scaffoldBackgroundColor,
      );
    }
  });

  testWidgets('taps wait for the intro, then reach the app', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(onTap: () => taps++));

    await tester.tap(find.text('Sales'), warnIfMissed: false);
    expect(taps, 0);

    await tester.pumpAndSettle();
    await tester.tap(find.text('Sales'));
    expect(taps, 1);
  });

  testWidgets('screen readers go straight to the app', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app());

    expect(find.bySemanticsLabel('Sales'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('with Reduce Motion it is a short fade', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(app());
    expect(intro, findsOneWidget);

    await tester.pump(garageIntroReducedDuration);
    await tester.pump(const Duration(milliseconds: 17));
    expect(intro, findsNothing);
  });

  testWidgets('it plays once, not again when the app rebuilds', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(intro, findsNothing);

    await tester.pumpWidget(app(onTap: () {}));
    await tester.pump();
    expect(intro, findsNothing);
  });

  test('the door meets the ground and sits inside the walls', () {
    final body = garageBodyPath(const Size.square(1)).getBounds();
    expect(garageOpening.left, greaterThan(body.left));
    expect(garageOpening.right, lessThan(body.right));
    expect(garageOpening.bottom, greaterThanOrEqualTo(body.bottom));
  });

  test('the garage is the tab bar highlight green in both modes', () {
    expect(
      garageGreen,
      buymourTheme(Brightness.light).colorScheme.secondaryContainer,
    );
    expect(
      garageGreenDark,
      buymourTheme(Brightness.dark).colorScheme.secondaryContainer,
    );
  });
}
