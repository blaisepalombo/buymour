import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Sale detailSale() {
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
}
