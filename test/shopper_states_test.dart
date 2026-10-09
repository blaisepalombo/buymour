import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Sale detailSale({List<String> photoUrls = const []}) {
  return Sale(
    id: 'sale-1',
    title: 'Neighborhood sale',
    address: '123 Main Street',
    time: 'Oct 10 · 8:00 AM–2:00 PM',
    description: 'Furniture, tools, and household items.',
    categories: const ['Furniture', 'Tools'],
    color: const Color(0xFF6C4CF1),
    pinAlignment: Alignment.center,
    latitude: 40.7608,
    longitude: -111.8910,
    startsAt: DateTime(2026, 10, 10, 8),
    endsAt: DateTime(2026, 10, 10, 14),
    photoUrls: photoUrls,
  );
}

Widget listApp({
  List<Sale> sales = const [],
  bool isLoading = false,
  bool isOffline = false,
  Object? error,
  VoidCallback? onRetry,
}) {
  return MaterialApp(
    home: SalesListScreen(
      sales: sales,
      isLoading: isLoading,
      isOffline: isOffline,
      error: error,
      onRetry: onRetry ?? () {},
    ),
  );
}

void main() {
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

  testWidgets('sale detail shows shopper-critical information', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: SaleDetailScreen(sale: detailSale())),
    );

    expect(find.text('Neighborhood sale'), findsNWidgets(2));
    expect(find.text('Sat, Oct 10, 2026 · 8:00 AM–2:00 PM'), findsOneWidget);
    expect(find.text('123 Main Street'), findsOneWidget);
    expect(find.text('Furniture'), findsOneWidget);
    expect(find.text('About this sale'), findsOneWidget);
    expect(find.text('Get directions'), findsOneWidget);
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

  testWidgets('tapping outside a full-screen photo closes the viewer', (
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

    await tester.tapAt(const Offset(20, 20));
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

  test('black padding around a contained photo is dismissible', () {
    const viewport = Size(300, 300);
    const widePhoto = Size(300, 150);

    expect(
      isOutsideContainedPhoto(
        tapPosition: const Offset(150, 40),
        photoSize: widePhoto,
        viewportSize: viewport,
      ),
      isTrue,
    );
    expect(
      isOutsideContainedPhoto(
        tapPosition: const Offset(150, 150),
        photoSize: widePhoto,
        viewportSize: viewport,
      ),
      isFalse,
    );
  });
}
