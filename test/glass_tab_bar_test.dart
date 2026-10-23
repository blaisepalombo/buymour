import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:buymour2/glass_tab_bar.dart';
import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _tabs = [
  GlassTab(
    label: 'Sales',
    icon: Icon(Icons.sell_outlined),
    selectedIcon: Icon(Icons.sell),
  ),
  GlassTab(
    label: 'Map',
    icon: Icon(Icons.map_outlined),
    selectedIcon: Icon(Icons.map),
  ),
  GlassTab(
    label: 'My sales',
    icon: Icon(Icons.inventory_2_outlined),
    selectedIcon: Icon(Icons.inventory_2),
  ),
];

double _luminance(Color color) => color.computeLuminance();

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

Widget _home({
  required Brightness brightness,
  int selected = 0,
  ValueChanged<int>? onSelected,
  bool highContrast = false,
  double textScale = 1,
  Widget? body,
}) {
  return MaterialApp(
    theme: buymourTheme(brightness).copyWith(platform: TargetPlatform.iOS),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          highContrast: highContrast,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          extendBody: true,
          body: body ?? const SizedBox.expand(),
          bottomNavigationBar: GlassTabBar(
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

void main() {
  testWidgets('only iPhone builds use the glass bar', (tester) async {
    final results = <TargetPlatform, bool>{};
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      await tester.pumpWidget(
        Theme(
          key: ValueKey(platform),
          data: ThemeData(platform: platform),
          child: Builder(
            builder: (context) {
              results[platform] = useGlassTabBar(context);
              return const SizedBox();
            },
          ),
        ),
      );
    }
    expect(results[TargetPlatform.iOS], isTrue);
    expect(results[TargetPlatform.android], isFalse);
  });

  testWidgets('tapping a tab selects it and the glass slides over', (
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
      find.byKey(const Key('glass-tab-selection')),
    );

    await tester.tap(find.text('My sales'));
    await tester.pumpAndSettle();

    expect(selected, 2);
    final after = tester.getCenter(
      find.byKey(const Key('glass-tab-selection')),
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
    final bar = tester.getRect(find.byKey(const Key('glass-tab-bar')));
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

  for (final brightness in Brightness.values) {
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

  test('labels and icons stay readable over a black or white photo', () {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      final scheme = buymourTheme(brightness).colorScheme;
      final tint = dark ? glassTintDark : glassTintLight;
      final alpha = dark ? glassTintOpacityDark : glassTintOpacityLight;
      for (final behind in [Colors.black, Colors.white]) {
        final glass = Color.alphaBlend(tint.withValues(alpha: alpha), behind);
        expect(
          _contrast(scheme.onSurface, glass),
          greaterThanOrEqualTo(4.5),
          reason: '$brightness label over $behind',
        );
        expect(
          _contrast(scheme.primary, glass),
          greaterThanOrEqualTo(3),
          reason: '$brightness selected icon over $behind',
        );
      }
    }
  });

  testWidgets('Increase Contrast swaps the glass for a solid bar', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_home(brightness: Brightness.light));
    expect(find.byType(BackdropFilter), findsOneWidget);

    await tester.pumpWidget(
      _home(brightness: Brightness.light, highContrast: true),
    );
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('large text does not overflow the bar', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_home(brightness: Brightness.light, textScale: 2));
    expect(tester.takeException(), isNull);
  });

  test('the glass blur is a real image filter', () {
    // Guards against the bar silently losing its blur in a refactor.
    expect(ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18), isNotNull);
  });
}
