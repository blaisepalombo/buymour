import 'dart:async';
import 'dart:math' as math;

import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class MemoryPreferenceStore extends SaleDraftStore {
  final providers = <String, DirectionsProvider>{};
  ThemeMode savedThemeMode = ThemeMode.system;
  SalesViewMode? savedSalesView;

  @override
  Future<void> clear() async {}

  @override
  Future<SaleDraft?> load() async => null;

  @override
  Future<void> save(SaleDraft draft) async {}

  @override
  Future<DirectionsProvider?> loadDirectionsProvider(String accountId) async =>
      providers[accountId];

  @override
  Future<void> saveDirectionsProvider(
    String accountId,
    DirectionsProvider provider,
  ) async {
    providers[accountId] = provider;
  }

  @override
  Future<ThemeMode> loadThemeMode() async => savedThemeMode;

  @override
  Future<void> saveThemeMode(ThemeMode themeMode) async {
    savedThemeMode = themeMode;
  }

  @override
  Future<SalesViewMode?> loadSalesView() async => savedSalesView;

  @override
  Future<void> saveSalesView(SalesViewMode view) async {
    savedSalesView = view;
  }
}

Sale detailSale({
  List<String> photoUrls = const [],
  String type = 'Garage sale',
  String id = 'sale-1',
  String title = 'Neighborhood sale',
  List<SaleDayHours> schedule = const [],
}) {
  final startsAt = schedule.isEmpty
      ? DateTime(2026, 10, 10, 8)
      : schedule.first.startsAt;
  final endsAt = schedule.isEmpty
      ? DateTime(2026, 10, 10, 14)
      : schedule.last.endsAt;
  return Sale(
    id: id,
    title: title,
    address: '123 Main Street',
    time: 'Oct 10 · 8:00 AM–2:00 PM',
    description: 'Furniture, tools, and household items.',
    categories: const ['Furniture', 'Tools'],
    color: const Color(0xFF6C4CF1),
    pinAlignment: Alignment.center,
    type: type,
    latitude: 40.7608,
    longitude: -111.8910,
    startsAt: startsAt,
    endsAt: endsAt,
    photoUrls: photoUrls,
    schedule: schedule,
  );
}

Widget listApp({
  List<Sale> sales = const [],
  bool hasUpcomingSales = false,
  ShopperFilters filters = const ShopperFilters(),
  VoidCallback? onOpenFilters,
  VoidCallback? onClearFilters,
  ValueChanged<ShopperFilters>? onFiltersChanged,
  bool isLoading = false,
  bool isOffline = false,
  Object? error,
  VoidCallback? onRetry,
  Future<void> Function()? onRefresh,
  DisplayPreferences? displayPreferences,
  Widget? areaBar,
  NearbyEmptyState? nearbyEmptyState,
}) {
  return MaterialApp(
    home: SalesListScreen(
      sales: sales,
      hasUpcomingSales: hasUpcomingSales,
      filters: filters,
      onOpenFilters: onOpenFilters,
      onClearFilters: onClearFilters,
      onFiltersChanged: onFiltersChanged,
      isLoading: isLoading,
      isOffline: isOffline,
      error: error,
      onRetry: onRetry ?? () {},
      onRefresh: onRefresh,
      // A fresh preference per test so a saved list/grid choice can't leak.
      displayPreferences: displayPreferences ?? DisplayPreferences(),
      areaBar: areaBar,
      nearbyEmptyState: nearbyEmptyState,
    ),
  );
}

Widget mapApp(
  Sale sale, {
  List<Sale> moreSales = const [],
  LatLng? shopperLocation,
  Future<LatLng?> Function()? onLocateMe,
  ThemeData? theme,
  ValueChanged<bool>? onSaleOpenChanged,
}) {
  return MaterialApp(
    theme: theme,
    home: Scaffold(
      body: MapScreen(
        sales: [sale, ...moreSales],
        shopperLocation: shopperLocation,
        onLocateMe: onLocateMe,
        isLoading: false,
        isOffline: false,
        error: null,
        onRetry: () {},
        onSaleOpenChanged: onSaleOpenChanged,
      ),
    ),
  );
}

void main() {
  test('BuyMour provides a system-ready dark color scheme', () {
    final theme = buymourTheme(Brightness.dark);

    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, const Color(0xFF171512));
    expect(theme.cardTheme.color, const Color(0xFF211E1A));
    final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(cardShape.side.color, const Color(0xFF433C35));
  });

  test('BuyMour cards remain distinct in light mode', () {
    final theme = buymourTheme(Brightness.light);

    expect(theme.cardTheme.color, const Color(0xFFFFFCF7));
    final cardShape = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(cardShape.side.color, const Color(0xFFE3D9CC));
    expect(theme.cardTheme.color, isNot(theme.scaffoldBackgroundColor));
  });

  test('palette meets WCAG AA contrast in light and dark mode', () {
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
    }

    for (final brightness in Brightness.values) {
      final theme = buymourTheme(brightness);
      final scheme = theme.colorScheme;
      final card = theme.cardTheme.color!;
      final page = theme.scaffoldBackgroundColor;

      expect(contrast(scheme.onPrimary, scheme.primary), greaterThan(4.5));
      expect(contrast(scheme.primary, card), greaterThan(4.5));
      expect(contrast(scheme.onSurfaceVariant, card), greaterThan(4.5));
      expect(contrast(scheme.onSurfaceVariant, page), greaterThan(4.5));
      expect(contrast(scheme.primary, page), greaterThan(4.5));
      expect(contrast(scheme.outline, card), greaterThan(3));

      const selected = {WidgetState.selected};
      final picker = theme.timePickerTheme;
      final periodFill = picker.dayPeriodColor!;
      final periodText = picker.dayPeriodTextColor!;
      expect(
        (periodFill as WidgetStateColor).resolve(selected),
        scheme.primary,
      );
      expect(
        contrast(
          (periodText as WidgetStateColor).resolve(selected),
          periodFill.resolve(selected),
        ),
        greaterThan(4.5),
      );
      for (final type in [
        'Garage sale',
        'Yard sale',
        'Estate sale',
        'Community sale',
        'Moving sale',
        'Church sale',
        'Other',
      ]) {
        final color = mapMarkerColorForSaleType(type);
        expect(contrast(color, card), greaterThan(3), reason: type);
        expect(contrast(color, page), greaterThan(3), reason: type);
        expect(contrast(Colors.white, color), greaterThan(3), reason: type);
        final label = saleTypeTextColor(scheme, type);
        final tint = saleTypeTintColor(scheme, type);
        expect(contrast(label, card), greaterThan(4.5), reason: type);
        expect(contrast(label, tint), greaterThan(4.5), reason: type);
        expect(contrast(color, tint), greaterThan(3), reason: type);
      }
    }
  });

  testWidgets('sales list shows its loading state', (tester) async {
    await tester.pumpWidget(listApp(isLoading: true));

    expect(find.text('Loading sales…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('shopper Sales and Map pages do not show account settings', (
    tester,
  ) async {
    await tester.pumpWidget(listApp(sales: [detailSale()]));
    expect(find.byTooltip('Settings and privacy'), findsNothing);

    await tester.pumpWidget(mapApp(detailSale()));
    expect(find.byTooltip('Settings and privacy'), findsNothing);
  });

  testWidgets('sales list shows a useful empty state', (tester) async {
    await tester.pumpWidget(listApp());

    expect(find.text('No upcoming sales yet'), findsOneWidget);
    expect(find.text('Newly posted sales will appear here.'), findsOneWidget);
  });

  testWidgets('empty states line up whatever the message length', (
    tester,
  ) async {
    await tester.pumpWidget(listApp());
    final shortTitleTop = tester
        .getTopLeft(find.text('No upcoming sales yet'))
        .dy;

    await tester.pumpWidget(
      listApp(
        hasUpcomingSales: true,
        nearbyEmptyState: NearbyEmptyState(
          areaLabel: 'Nashville, TN',
          maxDistanceMiles: 50,
          onChangeArea: () {},
          onShowAllSales: () {},
        ),
      ),
    );
    // A longer message and two buttons below don't move the title.
    expect(
      tester.getTopLeft(find.text('No sales near Nashville, TN yet')).dy,
      shortTitleTop,
    );
  });

  testWidgets('says when sales exist only farther away', (tester) async {
    var changedArea = false;
    var showedAll = false;
    await tester.pumpWidget(
      listApp(
        hasUpcomingSales: true,
        nearbyEmptyState: NearbyEmptyState(
          areaLabel: 'Nashville, TN',
          maxDistanceMiles: 50,
          onChangeArea: () => changedArea = true,
          onShowAllSales: () => showedAll = true,
        ),
      ),
    );

    expect(find.text('No sales near Nashville, TN yet'), findsOneWidget);
    expect(find.text('No upcoming sales yet'), findsNothing);
    await tester.tap(find.text('Change area'));
    await tester.tap(find.text('Show all sales'));
    expect(changedArea, isTrue);
    expect(showedAll, isTrue);
  });

  testWidgets('the Map filter sheet has no distance section', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ShopperFilterSheet(
            initialFilters: ShopperFilters(),
            saleTypes: ['Garage sale', 'Estate sale'],
            categories: [],
            showDistance: false,
          ),
        ),
      ),
    );
    expect(find.text('Sale type'), findsOneWidget);
    expect(find.text('Distance'), findsNothing);
    expect(find.text('50 mi'), findsNothing);
  });

  testWidgets('location button shows where sales are listed from', (
    tester,
  ) async {
    var opened = 0;
    Widget bar({
      String? areaLabel,
      bool usingMyLocation = false,
      String? myLocationLabel,
    }) => listApp(
      areaBar: BrowseAreaBar(
        areaLabel: areaLabel,
        usingMyLocation: usingMyLocation,
        myLocationLabel: myLocationLabel,
        onPressed: () => opened++,
      ),
    );

    await tester.pumpWidget(bar());
    expect(find.text('Set your location'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sales-browse-area')));
    expect(opened, 1);

    // Until the city name is looked up.
    await tester.pumpWidget(bar(usingMyLocation: true));
    expect(find.text('Near you'), findsOneWidget);

    await tester.pumpWidget(
      bar(usingMyLocation: true, myLocationLabel: 'Rexburg, ID'),
    );
    expect(find.text('Near Rexburg, ID'), findsOneWidget);

    await tester.pumpWidget(bar(areaLabel: 'Gilbert, AZ'));
    expect(find.text('Near Gilbert, AZ'), findsOneWidget);
    // Distance lives in Filters, not on the button.
    expect(find.textContaining(' mi'), findsNothing);
  });

  testWidgets('says when my location cannot be found', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BrowseAreaSheet(onUseMyLocation: () async => null),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('browse-use-my-location')));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't find your location"), findsOneWidget);
    final apply = find.byKey(const Key('apply-browse-area'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
  });

  testWidgets('asks where the shopper is after they decline location', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: BrowseAreaSheet(askingWhereShopperIs: true)),
      ),
    );
    expect(find.text('Where are you shopping?'), findsOneWidget);
    expect(
      find.text('Enter a city or ZIP code to see sales near you.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('browse-use-my-location')), findsNothing);
  });

  testWidgets('area sheet fills in and returns my location', (tester) async {
    BrowseAreaChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                choice = await showModalBottomSheet<BrowseAreaChoice>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => BrowseAreaSheet(
                    onUseMyLocation: () async => 'Rexburg, ID',
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Nothing chosen yet, so there's nothing to show.
    final apply = find.byKey(const Key('apply-browse-area'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    // Distance is set in Filters, not here.
    expect(find.text('25 mi'), findsNothing);

    await tester.tap(find.byKey(const Key('browse-use-my-location')));
    await tester.pumpAndSettle();
    // The city fills in so the shopper can see their location was found.
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('browse-area-search')))
          .controller!
          .text,
      'Rexburg, ID',
    );
    await tester.tap(apply);
    await tester.pumpAndSettle();

    expect(choice, isNotNull);
    expect(choice!.area, isNull);
  });

  testWidgets('sales list error state retries', (tester) async {
    var retryCount = 0;
    await tester.pumpWidget(
      listApp(error: Exception('offline'), onRetry: () => retryCount++),
    );

    expect(find.text('Could not load sales'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    expect(retryCount, 1);
  });

  testWidgets('offline state explains how to recover', (tester) async {
    await tester.pumpWidget(listApp(isOffline: true));

    expect(find.text('You appear to be offline'), findsOneWidget);
    expect(
      find.text('Connect to the internet to find current sales.'),
      findsOneWidget,
    );
  });

  testWidgets('filtered empty state is distinct and can be cleared', (
    tester,
  ) async {
    var clearCount = 0;
    await tester.pumpWidget(
      listApp(
        hasUpcomingSales: true,
        filters: const ShopperFilters(date: SaleDateFilter.today),
        onClearFilters: () => clearCount++,
      ),
    );

    expect(find.text('No sales match these filters'), findsOneWidget);
    expect(find.text('No upcoming sales yet'), findsNothing);
    await tester.tap(find.text('Clear filters'));
    expect(clearCount, 1);
  });

  testWidgets('active filters are visible and individually removable', (
    tester,
  ) async {
    ShopperFilters? updatedFilters;
    await tester.pumpWidget(
      listApp(
        sales: [detailSale()],
        hasUpcomingSales: true,
        filters: const ShopperFilters(
          categories: {'Furniture'},
          date: SaleDateFilter.thisWeekend,
        ),
        onFiltersChanged: (filters) => updatedFilters = filters,
      ),
    );

    expect(find.byKey(const Key('active-filter-chips')), findsOneWidget);
    expect(find.text('Furniture'), findsOneWidget);
    expect(find.text('This weekend'), findsOneWidget);

    tester.widget<InputChip>(find.byType(InputChip).first).onDeleted!();
    await tester.pump();
    expect(updatedFilters, isNotNull);
    expect(updatedFilters!.categories, isEmpty);
    expect(updatedFilters!.date, SaleDateFilter.thisWeekend);
  });

  testWidgets('sales controls share one toolbar and scroll with results', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      listApp(
        sales: List.generate(8, (index) => detailSale(id: 'sale-$index')),
        filters: const ShopperFilters(categories: {'Furniture'}),
        onFiltersChanged: (_) {},
      ),
    );

    final filterButton = find.byKey(const Key('sales-filter-button'));
    final activeFilters = find.byKey(const Key('active-filter-chips'));
    final viewToggle = find.byKey(const Key('sales-view-toggle'));
    expect(filterButton, findsOneWidget);
    expect(activeFilters, findsOneWidget);
    expect(viewToggle, findsOneWidget);
    expect(
      tester.getCenter(filterButton).dx,
      lessThan(tester.getCenter(activeFilters).dx),
    );
    expect(
      tester.getCenter(activeFilters).dx,
      lessThan(tester.getCenter(viewToggle).dx),
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();

    expect(filterButton, findsNothing);
    expect(viewToggle, findsNothing);
  });

  testWidgets('map marker opens a preview before sale details', (tester) async {
    final sale = detailSale();
    await tester.pumpWidget(mapApp(sale));

    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onTap!();
    await tester.pump();

    expect(find.byKey(const Key('map-sale-preview')), findsOneWidget);
    expect(find.text('Neighborhood sale'), findsOneWidget);
    expect(find.text('123 Main Street'), findsOneWidget);
    expect(find.text('About this sale'), findsNothing);

    await tester.tap(find.byKey(const Key('map-sale-preview')));
    await tester.pumpAndSettle();

    expect(find.text('About this sale'), findsOneWidget);
  });

  test('map pin colors are stable and unknown types use the fallback', () {
    for (final type in [
      'Garage sale',
      'Yard sale',
      'Estate sale',
      'Community sale',
      'Moving sale',
      'Church sale',
      'Other',
    ]) {
      final colorHue = HSVColor.fromColor(mapMarkerColorForSaleType(type)).hue;
      expect(mapMarkerHueForSaleType(type), closeTo(colorHue, 3), reason: type);
    }
    expect(
      mapMarkerHueForSaleType('Something new'),
      mapMarkerHueForSaleType('Other'),
    );
    expect(mapPinSaleType('Something new'), 'Other');
  });

  test('sale type labels capitalize Sale without changing stored values', () {
    expect(saleTypeDisplayLabel('Garage sale'), 'Garage Sale');
    expect(saleTypeDisplayLabel('Yard sale'), 'Yard Sale');
    expect(saleTypeDisplayLabel('Estate sale'), 'Estate Sale');
    expect(saleTypeDisplayLabel('Community sale'), 'Community Sale');
    expect(saleTypeDisplayLabel('Moving sale'), 'Moving Sale');
    expect(saleTypeDisplayLabel('Church sale'), 'Church Sale');
    expect(saleTypeDisplayLabel('Other'), 'Other');
    expect(mapPinSaleType('Garage sale'), 'Garage sale');
  });

  testWidgets('map pin legend explains colors used by visible sales', (
    tester,
  ) async {
    await tester.pumpWidget(mapApp(detailSale(type: 'Estate sale')));

    expect(find.text('Pin colors'), findsOneWidget);
    expect(find.text('Estate Sale'), findsNothing);

    await tester.tap(find.byKey(const Key('map-pin-legend')));
    await tester.pump();

    expect(find.text('Estate Sale'), findsOneWidget);
    expect(find.text('Garage Sale'), findsNothing);
  });

  testWidgets('selected map pin is identified in the legend', (tester) async {
    await tester.pumpWidget(mapApp(detailSale()));

    var map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onTap!();
    await tester.pump();
    await tester.tap(find.byKey(const Key('map-pin-legend')));
    await tester.pump();

    expect(find.text('Outline = selected'), findsOneWidget);
    map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.markers.single.zIndexInt, 1);
  });

  testWidgets('tapping elsewhere on the map dismisses the sale preview', (
    tester,
  ) async {
    await tester.pumpWidget(mapApp(detailSale()));

    var map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onTap!();
    await tester.pump();
    expect(find.byKey(const Key('map-sale-preview')), findsOneWidget);

    map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.onTap!(const LatLng(40.7609, -111.8911));
    await tester.pump();

    expect(find.byKey(const Key('map-sale-preview')), findsNothing);
    expect(find.text('1 upcoming sale'), findsOneWidget);
  });

  testWidgets('pulling down at the top of Sales refreshes it', (tester) async {
    final finish = Completer<void>();
    var refreshes = 0;
    await tester.pumpWidget(
      listApp(
        sales: [detailSale()],
        hasUpcomingSales: true,
        onRefresh: () {
          refreshes++;
          return finish.future;
        },
      ),
    );

    await tester.fling(find.byType(SaleCard), const Offset(0, 400), 1000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(refreshes, 1);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);

    finish.complete();
    await tester.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('screen readers can refresh Sales without the gesture', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var refreshes = 0;
    await tester.pumpWidget(
      listApp(
        sales: [detailSale()],
        hasUpcomingSales: true,
        onRefresh: () async => refreshes++,
      ),
    );

    final node = tester.getSemantics(find.byType(RefreshIndicator));
    final action = node.getSemanticsData().customSemanticsActionIds!.single;
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.customAction,
        viewId: tester.view.viewId,
        nodeId: node.id,
        arguments: action,
      ),
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);
    handle.dispose();
  });

  group('map sale sheet', () {
    Finder visible(String text) => find.text(text).hitTestable();
    final handle = find.byKey(const Key('map-sale-sheet-handle'));
    final sheet = find.byKey(const Key('map-sale-preview'));

    Future<void> openSheet(WidgetTester tester) async {
      await tester.pumpWidget(mapApp(detailSale()));
      tester.widget<GoogleMap>(find.byType(GoogleMap)).markers.single.onTap!();
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(visible('About this sale'), findsNothing);
    }

    bool pinSelected(WidgetTester tester) =>
        tester
            .widget<GoogleMap>(find.byType(GoogleMap, skipOffstage: false))
            .markers
            .single
            .zIndexInt ==
        1;

    testWidgets('the handle grows the preview into the full sale page', (
      tester,
    ) async {
      await openSheet(tester);
      final mapHeight = tester.getSize(find.byType(MapScreen)).height;

      await tester.tap(handle);
      await tester.pumpAndSettle();

      expect(visible('About this sale'), findsOneWidget);
      expect(find.byType(BackButton).hitTestable(), findsOneWidget);
      expect(tester.getSize(sheet).height, closeTo(mapHeight, 1));
    });

    testWidgets('the preview floats as its own rounded card', (tester) async {
      await openSheet(tester);
      final map = tester.getRect(find.byType(MapScreen));
      final card = tester.getRect(sheet);

      expect(card.left, map.left + 12);
      expect(card.right, map.right - 12);
      expect(card.bottom, closeTo(map.bottom - 8, 1));
      final shape =
          tester.widget<Material>(sheet).shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(20));
    });

    testWidgets('the back arrow shrinks it back to the preview', (
      tester,
    ) async {
      await openSheet(tester);
      await tester.tap(handle);
      await tester.pumpAndSettle();

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(visible('About this sale'), findsNothing);
      expect(handle.hitTestable(), findsOneWidget);
      expect(pinSelected(tester), isTrue);
    });

    testWidgets('system Back shrinks it back to the preview', (tester) async {
      await openSheet(tester);
      await tester.tap(handle);
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(visible('About this sale'), findsNothing);
      expect(handle.hitTestable(), findsOneWidget);
      expect(pinSelected(tester), isTrue);
    });

    testWidgets(
      'swiping up grows it and dragging the top bar down shrinks it',
      (tester) async {
        await openSheet(tester);

        await tester.fling(handle, const Offset(0, -200), 1500);
        await tester.pumpAndSettle();
        expect(visible('About this sale'), findsOneWidget);

        await tester.fling(find.byType(AppBar), const Offset(0, 300), 1500);
        await tester.pumpAndSettle();
        expect(visible('About this sale'), findsNothing);
        expect(handle.hitTestable(), findsOneWidget);
      },
    );

    testWidgets('a small drag follows the finger, then settles back', (
      tester,
    ) async {
      await openSheet(tester);
      final collapsedHeight = tester.getSize(sheet).height;

      final gesture = await tester.startGesture(tester.getCenter(handle));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getSize(sheet).height, greaterThan(collapsedHeight + 20));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getSize(sheet).height, closeTo(collapsedHeight, 1));
      expect(visible('About this sale'), findsNothing);
    });

    testWidgets('swiping the preview down dismisses it', (tester) async {
      await openSheet(tester);

      await tester.fling(handle, const Offset(0, 200), 1500);
      await tester.pumpAndSettle();

      expect(sheet, findsNothing);
      expect(find.text('1 upcoming sale'), findsOneWidget);
    });

    testWidgets('screen readers can dismiss the preview', (tester) async {
      await openSheet(tester);
      final dismissible = tester.widget<Semantics>(
        find.ancestor(
          of: sheet,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Semantics && widget.properties.onDismiss != null,
          ),
        ),
      );

      dismissible.properties.onDismiss!();
      await tester.pumpAndSettle();

      expect(sheet, findsNothing);
    });

    testWidgets('stray map taps while open or right after Back keep the sale', (
      tester,
    ) async {
      await openSheet(tester);
      await tester.tap(handle);
      await tester.pumpAndSettle();

      // A click on the open page that also reaches the map underneath.
      tester.widget<GoogleMap>(find.byType(GoogleMap).first).onTap!(
        const LatLng(43.8, -111.8),
      );
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      // The Back click reaching the map right after.
      tester.widget<GoogleMap>(find.byType(GoogleMap).first).onTap!(
        const LatLng(43.8, -111.8),
      );
      await tester.pumpAndSettle();

      expect(sheet, findsOneWidget);
      expect(pinSelected(tester), isTrue);
    });

    testWidgets('a fully open sale says so, so the tab bar can step aside', (
      tester,
    ) async {
      final changes = <bool>[];
      await tester.pumpWidget(
        mapApp(detailSale(), onSaleOpenChanged: changes.add),
      );
      tester.widget<GoogleMap>(find.byType(GoogleMap)).markers.single.onTap!();
      await tester.pumpAndSettle();
      expect(changes, isEmpty);

      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(changes, [true]);
      expect(find.byKey(const Key('sale-action-bar')), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(changes, [true, false]);
    });

    testWidgets('choosing another pin shows the new sale photo', (
      tester,
    ) async {
      await tester.pumpWidget(
        mapApp(
          detailSale(id: 'sale-1', photoUrls: const ['https://e.com/a.jpg']),
          moreSales: [
            detailSale(id: 'sale-2', photoUrls: const ['https://e.com/b.jpg']),
          ],
        ),
      );
      Marker marker(String id) => tester
          .widget<GoogleMap>(find.byType(GoogleMap))
          .markers
          .firstWhere((m) => m.markerId.value == id);

      marker('sale-1').onTap!();
      await tester.pumpAndSettle();
      marker('sale-2').onTap!();
      await tester.pumpAndSettle();

      final photos = tester.widgetList<Image>(
        find.byKey(const Key('map-sale-featured-photo')),
      );
      expect(photos.map((image) => (image.image as NetworkImage).url), [
        'https://e.com/b.jpg',
      ]);
    });

    testWidgets('with Reduce Motion it opens without animating', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await openSheet(tester);

      await tester.tap(handle);
      await tester.pump();

      expect(visible('About this sale'), findsOneWidget);
    });
  });

  testWidgets('map offers a control that requests and centers on location', (
    tester,
  ) async {
    var requestCount = 0;
    await tester.pumpWidget(
      mapApp(
        detailSale(),
        onLocateMe: () async {
          requestCount++;
          return const LatLng(43.826, -111.7897);
        },
      ),
    );

    await tester.tap(find.byKey(const Key('map-my-location-button')));
    await tester.pump();

    expect(requestCount, 1);
  });

  testWidgets('map location control shows progress during a cold lookup', (
    tester,
  ) async {
    final location = Completer<LatLng?>();
    await tester.pumpWidget(
      mapApp(detailSale(), onLocateMe: () => location.future),
    );

    await tester.tap(find.byKey(const Key('map-my-location-button')));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    location.complete(const LatLng(43.826, -111.7897));
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('map shows the device location when it is available', (
    tester,
  ) async {
    await tester.pumpWidget(
      mapApp(detailSale(), shopperLocation: const LatLng(43.826, -111.7897)),
    );

    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(map.myLocationEnabled, isTrue);
    expect(map.initialCameraPosition.target, const LatLng(43.826, -111.7897));
  });

  testWidgets('map sale preview loads the featured photo', (tester) async {
    const featuredPhoto = 'https://example.com/featured.jpg';
    await tester.pumpWidget(
      mapApp(detailSale(photoUrls: const [featuredPhoto])),
    );

    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onTap!();
    await tester.pump();

    final image = tester.widget<Image>(
      find.byKey(const Key('map-sale-featured-photo')),
    );
    expect((image.image as NetworkImage).url, featuredPhoto);
  });

  testWidgets('sale detail shows shopper-critical information', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: SaleDetailScreen(sale: detailSale())),
    );

    expect(find.text('Neighborhood sale'), findsOneWidget);
    expect(find.text('Sat, Oct 10 · 8 AM–2 PM'), findsOneWidget);
    expect(find.text('123 Main Street'), findsOneWidget);
    expect(find.text('Garage Sale'), findsOneWidget);
    expect(
      find.byKey(const Key('sale-type-symbol-Garage sale')),
      findsOneWidget,
    );
    expect(find.text('Furniture'), findsOneWidget);
    expect(find.text('About this sale'), findsOneWidget);
    expect(find.text('Get directions'), findsOneWidget);
  });

  testWidgets('sales cards label the sale type with a colored dot', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaleCard(
            sale: detailSale(type: 'Moving sale'),
            onTap: () {},
          ),
        ),
      ),
    );

    expect(find.text('Moving Sale'), findsOneWidget);
    expect(find.byKey(const Key('sale-type-dot-Moving sale')), findsOneWidget);
    expect(
      find.byKey(const Key('sale-type-symbol-Moving sale')),
      findsOneWidget,
    );
  });

  testWidgets('sale photos have a visible frame against light backgrounds', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buymourTheme(Brightness.light),
        home: Scaffold(
          body: SaleCard(
            sale: detailSale(
              id: 'framed',
              photoUrls: const ['https://example.com/white-photo.jpg'],
            ),
            onTap: () {},
          ),
        ),
      ),
    );

    final frame = tester.widget<Container>(
      find.byKey(const Key('sale-card-photo-frame-framed')),
    );
    final decoration = frame.decoration! as BoxDecoration;
    final border = decoration.border! as Border;
    expect(border.top.width, 1);
    expect(border.top.color, isNot(Colors.transparent));
  });

  test('long multi-day previews show only the days', () {
    final schedule = List.generate(
      4,
      (index) => SaleDayHours(
        startsAt: DateTime(2026, 10, 10 + index, 8 + index),
        endsAt: DateTime(2026, 10, 10 + index, 14),
      ),
    );

    expect(formatSalePreviewLine(schedule), 'Sat–Tue, Oct 10–13');
  });

  test('previews add the hours only when every day shares them', () {
    final schedule = [
      SaleDayHours(
        startsAt: DateTime(2026, 10, 10, 8),
        endsAt: DateTime(2026, 10, 10, 14),
      ),
      SaleDayHours(
        startsAt: DateTime(2026, 10, 11, 10),
        endsAt: DateTime(2026, 10, 11, 13),
      ),
    ];

    expect(formatSalePreviewLine(schedule), 'Sat–Sun, Oct 10–11');
    expect(
      formatSalePreviewLine([
        for (final day in [10, 11])
          SaleDayHours(
            startsAt: DateTime(2026, 10, day, 8),
            endsAt: DateTime(2026, 10, day, 14),
          ),
      ]),
      'Sat–Sun, Oct 10–11 · 8 AM–2 PM',
    );
  });

  test('card location keeps the useful street and city', () {
    expect(
      formatSaleCardLocation('3477 W 3800 S, Rexburg, ID 83440, USA'),
      '3477 W 3800 S · Rexburg',
    );
  });

  testWidgets('sales cards keep one-line and long schedules the same height', (
    tester,
  ) async {
    final longSchedule = List.generate(
      4,
      (index) => SaleDayHours(
        startsAt: DateTime(2026, 10, 10 + index, 8 + index),
        endsAt: DateTime(2026, 10, 10 + index, 14),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SaleCard(
                  sale: detailSale(id: 'short'),
                  onTap: () {},
                ),
                const SizedBox(height: 12),
                SaleCard(
                  sale: detailSale(id: 'long', schedule: longSchedule),
                  onTap: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final cards = find.byType(Card);
    expect(cards, findsNWidgets(2));
    expect(
      tester.getSize(cards.at(0)).height,
      tester.getSize(cards.at(1)).height,
    );
    expect(find.text('Sat–Tue, Oct 10–13'), findsOneWidget);
    for (final id in ['short', 'long']) {
      final photo = tester.getRect(find.byKey(Key('sale-card-photo-$id')));
      final schedule = tester.getRect(
        find.byKey(Key('sale-card-schedule-$id')),
      );
      final address = tester.getRect(find.byKey(Key('sale-card-address-$id')));
      final type = tester.getRect(find.byKey(Key('sale-card-type-$id')));
      final title = tester.getRect(find.byKey(Key('sale-card-title-$id')));
      expect((photo.bottom - address.bottom).abs(), lessThanOrEqualTo(1));
      expect(address.top - schedule.bottom, inInclusiveRange(0, 16));
      expect(type.top, lessThan(title.top));
      expect(
        tester
            .widget<SaleTypeLabel>(find.byKey(Key('sale-card-type-$id')))
            .fontSize,
        14,
      );
      expect(
        tester
            .widget<Text>(find.byKey(Key('sale-card-schedule-$id')))
            .style
            ?.fontSize,
        14,
      );
      expect(
        tester
            .widget<Text>(find.byKey(Key('sale-card-address-$id')))
            .style
            ?.fontSize,
        14,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide sales pages use a multi-column grid', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      listApp(
        sales: [
          detailSale(id: 'grid-1'),
          detailSale(id: 'grid-2'),
          detailSale(id: 'grid-3'),
        ],
      ),
    );

    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.byType(SaleCard), findsNWidgets(3));
  });

  testWidgets('shoppers can switch a phone sales page between list and grid', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      listApp(
        sales: [
          detailSale(
            id: 'mobile-1',
            type: 'Other',
            photoUrls: const [
              'https://example.com/first.jpg',
              'https://example.com/second.jpg',
            ],
          ),
          detailSale(id: 'mobile-2'),
        ],
      ),
    );

    expect(find.byKey(const Key('sales-view-toggle')), findsOneWidget);
    expect(find.byType(SliverList), findsOneWidget);
    expect(find.byType(SliverGrid), findsNothing);

    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();

    expect(find.byType(SliverGrid), findsOneWidget);
    final compactCard = tester.widget<SaleCard>(find.byType(SaleCard).first);
    expect(compactCard.compactGrid, isTrue);
    expect(find.byType(PageView), findsNothing);
    expect(find.text('1/2'), findsNothing);
    final type = tester.getRect(
      find.byKey(const Key('sale-card-type-mobile-1')),
    );
    final photo = tester.getRect(
      find.byKey(const Key('sale-card-photo-mobile-1')),
    );
    expect(type.bottom, lessThan(photo.top));
    expect(photo.height, closeTo(photo.width, 3));
    final chip = tester.getRect(
      find
          .descendant(
            of: find.byKey(const Key('sale-card-type-mobile-1')),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(chip.width, lessThan(photo.width * .75));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('List view'));
    await tester.pumpAndSettle();

    expect(find.byType(SliverList), findsOneWidget);
    expect(find.byType(SliverGrid), findsNothing);
  });

  testWidgets('the list or grid choice is remembered after reopening', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    final store = MemoryPreferenceStore();
    final preferences = DisplayPreferences();
    await preferences.initialize(store);
    final sales = [detailSale(id: 'kept-1'), detailSale(id: 'kept-2')];

    await tester.pumpWidget(
      listApp(sales: sales, displayPreferences: preferences),
    );
    await tester.tap(find.byTooltip('Grid view'));
    await tester.pumpAndSettle();
    expect(store.savedSalesView, SalesViewMode.grid);

    // Reopen the app: a new preferences object loads from the same store.
    await tester.pumpWidget(const SizedBox());
    final reopened = DisplayPreferences();
    await reopened.initialize(store);
    await tester.pumpWidget(
      listApp(sales: sales, displayPreferences: reopened),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.byType(SliverList), findsNothing);
  });

  testWidgets('grid card photos browse with visible controls', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 360,
            child: SaleCard(
              sale: detailSale(
                id: 'gallery',
                photoUrls: const [
                  'https://example.com/first.jpg',
                  'https://example.com/second.jpg',
                ],
              ),
              gridLayout: true,
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('1/2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sale-card-photo-next')));
    await tester.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);
  });

  test('directions links target the selected service', () {
    final sale = detailSale();
    expect(
      directionsUriForProvider(DirectionsProvider.appleMaps, sale).host,
      'maps.apple.com',
    );
    expect(
      directionsUriForProvider(DirectionsProvider.googleMaps, sale).host,
      'www.google.com',
    );
    expect(
      directionsUriForProvider(DirectionsProvider.waze, sale).host,
      'www.waze.com',
    );
  });

  test('directions preference is remembered for each profile', () async {
    final store = MemoryPreferenceStore();
    final firstSession = DirectionsPreferences();
    await firstSession.initialize(store, 'emily');
    await firstSession.setProvider(DirectionsProvider.appleMaps);

    final laterSession = DirectionsPreferences();
    await laterSession.initialize(store, 'emily');
    expect(laterSession.provider, DirectionsProvider.appleMaps);

    final otherProfile = DirectionsPreferences();
    await otherProfile.initialize(store, 'other-user');
    expect(otherProfile.provider, isNull);
  });

  testWidgets('first directions tap asks and later taps use the saved choice', (
    tester,
  ) async {
    final preferences = DirectionsPreferences();
    Uri? launchedUri;
    var launchCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SaleDetailScreen(
          sale: detailSale(),
          directionsPreferences: preferences,
          directionsLauncher: (uri) async {
            launchedUri = uri;
            launchCount++;
            return true;
          },
        ),
      ),
    );

    await tester.ensureVisible(find.text('Get directions'));
    await tester.tap(find.text('Get directions'));
    await tester.pumpAndSettle();
    expect(find.text('Choose directions app'), findsOneWidget);

    await tester.tap(find.text('Apple Maps'));
    await tester.pumpAndSettle();
    expect(preferences.provider, DirectionsProvider.appleMaps);
    expect(launchedUri?.host, 'maps.apple.com');
    expect(launchCount, 1);

    await tester.tap(find.text('Get directions'));
    await tester.pumpAndSettle();
    expect(find.text('Choose directions app'), findsNothing);
    expect(launchCount, 2);
  });

  testWidgets('sale detail shows the hours for every sale day', (tester) async {
    final sale = Sale(
      id: 'sale-2',
      title: 'Weekend sale',
      address: '123 Main Street',
      time: 'Weekend hours',
      description: 'Furniture, tools, and household items.',
      categories: const ['Furniture'],
      color: const Color(0xFF6C4CF1),
      pinAlignment: Alignment.center,
      latitude: 40.7608,
      longitude: -111.8910,
      startsAt: DateTime(2026, 10, 10, 8),
      endsAt: DateTime(2026, 10, 11, 13),
      schedule: [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 10, 8),
          endsAt: DateTime(2026, 10, 10, 16),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 11, 9),
          endsAt: DateTime(2026, 10, 11, 13),
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));

    expect(find.text('Sat, Oct 10 · 8 AM–4 PM'), findsOneWidget);
    expect(find.text('Sun, Oct 11 · 9 AM–1 PM'), findsOneWidget);
  });

  testWidgets('sale photos open, swipe, and close in the full-screen viewer', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SaleDetailScreen(
          sale: detailSale(
            photoUrls: const [
              'https://example.com/first.jpg',
              'https://example.com/second.jpg',
            ],
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.byKey(const ValueKey('sale-photo-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sale-photo-0')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('full-screen-photo-pages')), findsOneWidget);
    expect(find.byKey(const ValueKey('full-screen-photo-0')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('full-screen-photo-counter')),
        matching: find.text('1/2'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('previous-full-screen-photo')), findsOneWidget);
    expect(find.byKey(const Key('next-full-screen-photo')), findsOneWidget);

    await tester.tap(find.byKey(const Key('next-full-screen-photo')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('full-screen-photo-1')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('full-screen-photo-counter')),
        matching: find.text('2/2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('previous-full-screen-photo')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('full-screen-photo-counter')),
        matching: find.text('1/2'),
      ),
      findsOneWidget,
    );

    await tester.drag(
      find.byKey(const Key('full-screen-photo-pages')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('full-screen-photo-counter')),
        matching: find.text('2/2'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('close-photo-viewer')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('full-screen-photo-pages')), findsNothing);
  });

  testWidgets('tapping black padding beside a full-screen photo closes it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SaleDetailScreen(
          sale: detailSale(photoUrls: const ['https://example.com/photo.jpg']),
        ),
      ),
    );

    await tester.ensureVisible(find.byKey(const ValueKey('sale-photo-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sale-photo-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('full-screen-photo-pages')), findsOneWidget);

    await tester.tapAt(const Offset(20, 300));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('full-screen-photo-pages')), findsNothing);
  });

  test('after a refresh, only the new feed server data counts', () {
    // Right after pull to refresh, the builder still holds the old feed's
    // server snapshot while the new feed connects.
    expect(
      isFreshServerSnapshot(
        connectionState: ConnectionState.waiting,
        hasData: true,
        isFromCache: false,
      ),
      isFalse,
    );
    expect(
      isFreshServerSnapshot(
        connectionState: ConnectionState.active,
        hasData: true,
        isFromCache: true,
      ),
      isFalse,
    );
    expect(
      isFreshServerSnapshot(
        connectionState: ConnectionState.active,
        hasData: true,
        isFromCache: false,
      ),
      isTrue,
    );
  });

  test('cached snapshots do not immediately show a false offline state', () {
    expect(
      shouldShowOfflineSales(
        isFromCache: true,
        hasReceivedServerData: false,
        hasPendingWrites: false,
      ),
      isFalse,
    );
    expect(
      shouldShowOfflineSales(
        isFromCache: true,
        hasReceivedServerData: true,
        hasPendingWrites: false,
      ),
      isTrue,
    );
    expect(
      shouldShowOfflineSales(
        isFromCache: true,
        hasReceivedServerData: true,
        hasPendingWrites: true,
      ),
      isFalse,
    );
  });
}
