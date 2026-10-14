import 'dart:async';

import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

class MemoryPreferenceStore extends SaleDraftStore {
  final providers = <String, DirectionsProvider>{};
  ThemeMode savedThemeMode = ThemeMode.system;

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
}

Sale detailSale({
  List<String> photoUrls = const [],
  String type = 'Garage sale',
}) {
  return Sale(
    id: 'sale-1',
    title: 'Neighborhood sale',
    address: '123 Main Street',
    time: 'Oct 10 · 8:00 AM–2:00 PM',
    description: 'Furniture, tools, and household items.',
    categories: const ['Furniture', 'Tools'],
    color: const Color(0xFF6C4CF1),
    pinAlignment: Alignment.center,
    type: type,
    latitude: 40.7608,
    longitude: -111.8910,
    startsAt: DateTime(2026, 10, 10, 8),
    endsAt: DateTime(2026, 10, 10, 14),
    photoUrls: photoUrls,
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
    ),
  );
}

Widget mapApp(
  Sale sale, {
  LatLng? shopperLocation,
  Future<LatLng?> Function()? onLocateMe,
  ThemeData? theme,
}) {
  return MaterialApp(
    theme: theme,
    home: Scaffold(
      body: MapScreen(
        sales: [sale],
        shopperLocation: shopperLocation,
        onLocateMe: onLocateMe,
        isLoading: false,
        isOffline: false,
        error: null,
        onRetry: () {},
      ),
    ),
  );
}

void main() {
  test('BuyMour provides a system-ready dark color scheme', () {
    final theme = buymourTheme(Brightness.dark);

    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, const Color(0xFF121016));
  });

  testWidgets('sales list shows its loading state', (tester) async {
    await tester.pumpWidget(listApp(isLoading: true));

    expect(find.text('Loading sales…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('sales list shows a useful empty state', (tester) async {
    await tester.pumpWidget(listApp());

    expect(find.text('No upcoming sales yet'), findsOneWidget);
    expect(find.text('Newly posted sales will appear here.'), findsOneWidget);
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
    expect(mapMarkerHueForSaleType('Garage sale'), BitmapDescriptor.hueViolet);
    expect(mapMarkerHueForSaleType('Yard sale'), BitmapDescriptor.hueGreen);
    expect(mapMarkerHueForSaleType('Estate sale'), BitmapDescriptor.hueOrange);
    expect(
      mapMarkerHueForSaleType('Something new'),
      BitmapDescriptor.hueYellow,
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

  testWidgets('map sale preview has an explicit close action', (tester) async {
    await tester.pumpWidget(mapApp(detailSale()));

    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onTap!();
    await tester.pump();

    await tester.tap(find.byKey(const Key('close-map-sale-preview')));
    await tester.pump();

    expect(find.byKey(const Key('map-sale-preview')), findsNothing);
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
    expect(find.text('Sat, Oct 10, 2026 · 8:00 AM–2:00 PM'), findsOneWidget);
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

  testWidgets('sales cards label the sale type with its custom symbol', (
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
    expect(
      find.byKey(const Key('sale-type-symbol-Moving sale')),
      findsNWidgets(2),
    );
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
    await otherProfile.initialize(store, 'blaise');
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

    expect(find.text('Sat, Oct 10 · 8:00 AM–4:00 PM'), findsOneWidget);
    expect(find.text('Sun, Oct 11 · 9:00 AM–1:00 PM'), findsOneWidget);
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

    await tester.tap(find.byKey(const ValueKey('sale-photo-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('full-screen-photo-pages')), findsOneWidget);

    await tester.tapAt(const Offset(20, 300));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('full-screen-photo-pages')), findsNothing);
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
