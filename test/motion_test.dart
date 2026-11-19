import 'package:buymour2/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {bool reduceMotion = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: Scaffold(body: Center(child: child)),
  ),
);

double scaleXOf(WidgetTester tester, Key key) =>
    tester.widget<Transform>(find.byKey(key)).transform.storage[0];

void main() {
  testWidgets('map nav icon folds shut and opens when selected', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const AnimatedNavIcon(kind: NavIconKind.map, selected: false)),
    );
    expect(scaleXOf(tester, const Key('nav-icon-map')), 1);

    await tester.pumpWidget(
      host(const AnimatedNavIcon(kind: NavIconKind.map, selected: true)),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(scaleXOf(tester, const Key('nav-icon-map')), lessThan(.5));

    await tester.pumpAndSettle();
    expect(scaleXOf(tester, const Key('nav-icon-map')), closeTo(1, .001));
    expect(find.byIcon(Icons.map), findsOneWidget);
  });

  testWidgets('sales nav icon is a tag that swings when selected', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const AnimatedNavIcon(kind: NavIconKind.sales, selected: false)),
    );
    expect(find.byIcon(Icons.sell_outlined), findsOneWidget);

    await tester.pumpWidget(
      host(const AnimatedNavIcon(kind: NavIconKind.sales, selected: true)),
    );
    await tester.pump(const Duration(milliseconds: 80));
    final swinging = tester.widget<Transform>(
      find.byKey(const Key('nav-icon-sales')),
    );
    expect(swinging.transform.storage[1], isNot(0));
    expect(find.byIcon(Icons.sell), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('my sales box lid opens and closes when selected', (
    tester,
  ) async {
    BoxIconPainter painter() =>
        tester
                .widget<CustomPaint>(find.byKey(const Key('nav-icon-my-sales')))
                .painter!
            as BoxIconPainter;

    await tester.pumpWidget(
      host(
        const AnimatedNavIcon(kind: NavIconKind.myListings, selected: false),
      ),
    );
    expect(painter().lidOpen, 0);

    await tester.pumpWidget(
      host(const AnimatedNavIcon(kind: NavIconKind.myListings, selected: true)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(painter().lidOpen, greaterThan(.5));
    expect(painter().filled, isTrue);

    await tester.pumpAndSettle();
    expect(painter().lidOpen, 0);
  });

  testWidgets('nav icons stay still with Reduce Motion', (tester) async {
    await tester.pumpWidget(
      host(
        const AnimatedNavIcon(kind: NavIconKind.map, selected: false),
        reduceMotion: true,
      ),
    );
    await tester.pumpWidget(
      host(
        const AnimatedNavIcon(kind: NavIconKind.map, selected: true),
        reduceMotion: true,
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(scaleXOf(tester, const Key('nav-icon-map')), 1);
  });

  testWidgets('entrance motion fades in, and is skipped with Reduce Motion', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const EntranceMotion(animate: true, order: 0, child: Text('Card'))),
    );
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.text('Card'),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, lessThan(1));
    await tester.pumpAndSettle();
    expect(fade.opacity.value, 1);

    await tester.pumpWidget(
      host(
        const EntranceMotion(
          key: Key('reduced'),
          animate: true,
          order: 0,
          child: Text('Still'),
        ),
        reduceMotion: true,
      ),
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('reduced')),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
  });

  testWidgets('pressed cards shrink slightly and spring back', (tester) async {
    await tester.pumpWidget(
      host(
        const PressableScale(
          child: ColoredBox(
            color: Colors.green,
            child: SizedBox.square(dimension: 100),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, .98);

    await gesture.up();
    await tester.pump();
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('switching tabs fades the new tab in', (tester) async {
    Widget stack(int index) => host(
      FadeIndexedStack(index: index, children: const [Text('A'), Text('B')]),
    );
    FadeTransition fade() => tester.widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(FadeIndexedStack),
            matching: find.byType(FadeTransition),
          )
          .first,
    );

    await tester.pumpWidget(stack(0));
    expect(fade().opacity.value, 1);

    await tester.pumpWidget(stack(1));
    // The first frame of the new tab is already partly visible, never a
    // blank page (the My sales flicker).
    expect(fade().opacity.value, fadeIndexedStackStartOpacity);
    expect(fade().opacity.value, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 40));
    expect(fade().opacity.value, lessThan(1));

    await tester.pumpAndSettle();
    expect(fade().opacity.value, 1);
  });
}
