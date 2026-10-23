import 'package:buymour2/floating_tab_bar.dart';
import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _tabs = [
  FloatingTab(
    label: 'Sales',
    icon: Icon(Icons.sell_outlined),
    selectedIcon: Icon(Icons.sell),
  ),
  FloatingTab(
    label: 'Map',
    icon: Icon(Icons.map_outlined),
    selectedIcon: Icon(Icons.map),
  ),
  FloatingTab(
    label: 'My sales',
    icon: Icon(Icons.inventory_2_outlined),
    selectedIcon: Icon(Icons.inventory_2),
  ),
];

Widget _home({
  required Brightness brightness,
  int selected = 0,
  ValueChanged<int>? onSelected,
  bool highContrast = false,
  double textScale = 1,
  Widget? body,
}) {
  return MaterialApp(
    theme: buymourTheme(brightness),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          highContrast: highContrast,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          extendBody: true,
          body: body ?? const SizedBox.expand(),
          bottomNavigationBar: FloatingTabBar(
            tabs: _tabs,
            selectedIndex: selected,
            onDestinationSelected: onSelected ?? (_) {},
          ),
        ),
      ),
    ),
  );
}

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(393, 852);
  addTearDown(tester.view.reset);
}

BoxDecoration _barDecoration(WidgetTester tester) =>
    tester
            .widget<Container>(find.byKey(const Key('floating-tab-bar')))
            .decoration!
        as BoxDecoration;

void main() {
  testWidgets('the bar floats inset from the edges like a card', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_home(brightness: Brightness.light));
    final bar = tester.getRect(find.byKey(const Key('floating-tab-bar')));

    expect(bar.left, 16);
    expect(bar.right, 393 - 16);
    expect(bar.bottom, lessThan(852));
    expect(bar.height, floatingTabBarHeight);
  });

  for (final brightness in Brightness.values) {
    testWidgets('it uses the app card colors in ${brightness.name} mode', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(_home(brightness: brightness));
      final scheme = buymourTheme(brightness).colorScheme;
      final decoration = _barDecoration(tester);

      // Solid, no see-through glass.
      expect(decoration.color, scheme.surface);
      expect(decoration.color!.a, 1);
      expect((decoration.border! as Border).top.color, scheme.outlineVariant);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets(
      'the bar meets accessibility guidelines in ${brightness.name}',
      (tester) async {
        _phone(tester);
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(_home(brightness: brightness));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      },
    );
  }

  testWidgets('tapping a tab selects it and the highlight slides over', (
    tester,
  ) async {
    _phone(tester);
    var selected = 0;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => _home(
          brightness: Brightness.light,
          selected: selected,
          onSelected: (index) => setState(() => selected = index),
        ),
      ),
    );
    final before = tester.getCenter(
      find.byKey(const Key('floating-tab-selection')),
    );

    await tester.tap(find.text('My sales'));
    await tester.pumpAndSettle();

    expect(selected, 2);
    final after = tester.getCenter(
      find.byKey(const Key('floating-tab-selection')),
    );
    expect(after.dx, greaterThan(before.dx));
  });

  testWidgets('content gets room to scroll clear of the bar', (tester) async {
    _phone(tester);
    late double inset;
    await tester.pumpWidget(
      _home(
        brightness: Brightness.light,
        body: Builder(
          builder: (context) {
            inset = tabBarInset(context);
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final bar = tester.getRect(find.byKey(const Key('floating-tab-bar')));
    // The inset covers the bar and the gap beneath it.
    expect(inset, closeTo(852 - bar.top, 1));
  });

  testWidgets('screen readers hear each tab, its position, and the selection', (
    tester,
  ) async {
    _phone(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_home(brightness: Brightness.light, selected: 1));

    expect(
      tester.getSemantics(find.bySemanticsLabel('Map')),
      matchesSemantics(
        label: 'Map',
        hint: 'Tab 2 of 3',
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('Increase Contrast strengthens the outline', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _home(brightness: Brightness.light, highContrast: true),
    );
    final border = _barDecoration(tester).border! as Border;
    expect(
      border.top.color,
      buymourTheme(Brightness.light).colorScheme.outline,
    );
    expect(border.top.width, 1.5);
  });

  testWidgets('large text does not overflow the bar', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(brightness: Brightness.light, textScale: 2));
    expect(tester.takeException(), isNull);
  });
}
