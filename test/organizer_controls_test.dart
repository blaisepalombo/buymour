import 'package:buymour2/floating_tab_bar.dart';
import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Sale buildSale({
  String status = 'active',
  List<String> photoUrls = const [],
  List<SaleDayHours> schedule = const [],
}) {
  final startsAt = schedule.isEmpty
      ? DateTime.now().add(const Duration(hours: 1))
      : schedule.first.startsAt;
  final endsAt = schedule.isEmpty
      ? startsAt.add(const Duration(hours: 6))
      : schedule.last.endsAt;
  return Sale(
    id: 'sale-123',
    title: 'Test moving sale',
    address: '123 Test Street, Rexburg, ID',
    time: 'Oct 10, 2026 · 8:00 AM–2:00 PM',
    description: 'Furniture and household items for testing.',
    categories: const ['Furniture'],
    color: const Color(0xFF6C4CF1),
    pinAlignment: Alignment.center,
    type: 'Moving sale',
    status: status,
    startsAt: startsAt,
    endsAt: endsAt,
    ownerId: 'owner-123',
    latitude: 43.826,
    longitude: -111.7897,
    photoUrls: photoUrls,
    schedule: schedule,
  );
}

Widget buildMyListings({
  required Sale sale,
  Future<void> Function(Sale)? onEdit,
  Future<void> Function(Sale)? onEnd,
  Future<void> Function(Sale)? onDelete,
  VoidCallback? onCreateSale,
  VoidCallback? onImportSale,
}) {
  return MaterialApp(
    home: MyListingsScreen(
      sales: [sale],
      isLoading: false,
      isOffline: false,
      error: null,
      onRetry: () {},
      onEdit: onEdit ?? (_) async {},
      onEnd: onEnd ?? (_) async {},
      onDelete: onDelete ?? (_) async {},
      onCreateSale: onCreateSale ?? () {},
      onImportSale: onImportSale,
    ),
  );
}

void main() {
  testWidgets('My Sales exposes organizer controls', (tester) async {
    await tester.pumpWidget(buildMyListings(sale: buildSale()));

    expect(find.text('My sales'), findsOneWidget);
    expect(find.text('Test moving sale'), findsOneWidget);
    expect(find.text('Upcoming'), findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('End'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.byTooltip('Post a sale'), findsOneWidget);
    expect(find.byTooltip('Settings and privacy'), findsOneWidget);
  });

  for (final safeArea in [34.0, 0.0]) {
    testWidgets('the round post button sits above the tab bar '
        '(${safeArea == 0 ? 'no' : 'with a'} home indicator)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      tester.view.padding = FakeViewPadding(bottom: safeArea);
      tester.view.viewPadding = FakeViewPadding(bottom: safeArea);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            extendBody: true,
            body: MyListingsScreen(
              sales: [buildSale()],
              isLoading: false,
              isOffline: false,
              error: null,
              onRetry: () {},
              onEdit: (_) async {},
              onEnd: (_) async {},
              onDelete: (_) async {},
              onCreateSale: () {},
            ),
            bottomNavigationBar: FloatingTabBar(
              tabs: const [
                FloatingTab(
                  label: 'Sales',
                  icon: Icon(Icons.sell_outlined),
                  selectedIcon: Icon(Icons.sell),
                ),
                FloatingTab(
                  label: 'My sales',
                  icon: Icon(Icons.inventory_2_outlined),
                  selectedIcon: Icon(Icons.inventory_2),
                ),
              ],
              selectedIndex: 1,
              onDestinationSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final button = tester.getRect(find.byKey(const Key('post-sale-button')));
      final bar = tester.getRect(find.byKey(const Key('floating-tab-bar')));
      expect(button.bottom, closeTo(bar.top - 16, 1));
      expect(button.width, button.height);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .shape,
        isA<CircleBorder>(),
      );
    });
  }

  testWidgets('My Sales posting action starts the listing flow', (
    tester,
  ) async {
    var startedPosting = false;
    await tester.pumpWidget(
      buildMyListings(
        sale: buildSale(),
        onCreateSale: () => startedPosting = true,
      ),
    );

    await tester.tap(find.byTooltip('Post a sale'));

    expect(startedPosting, isTrue);
  });

  testWidgets('My Sales import action starts the private import flow', (
    tester,
  ) async {
    var startedImport = false;
    await tester.pumpWidget(
      buildMyListings(
        sale: buildSale(),
        onImportSale: () => startedImport = true,
      ),
    );

    await tester.tap(find.byKey(const Key('import-sale-button')));
    expect(startedImport, isTrue);
  });

  testWidgets('ending a sale requires confirmation', (tester) async {
    var endedSaleId = '';
    await tester.pumpWidget(
      buildMyListings(
        sale: buildSale(),
        onEnd: (sale) async => endedSaleId = sale.id!,
      ),
    );

    await tester.tap(find.text('End'));
    await tester.pumpAndSettle();

    expect(find.text('End this sale?'), findsOneWidget);
    expect(endedSaleId, isEmpty);

    await tester.tap(find.text('End sale'));
    await tester.pumpAndSettle();

    expect(endedSaleId, 'sale-123');
    expect(find.text('Sale ended.'), findsOneWidget);
  });

  testWidgets('deleting a sale requires confirmation', (tester) async {
    var deletedSaleId = '';
    await tester.pumpWidget(
      buildMyListings(
        sale: buildSale(),
        onDelete: (sale) async => deletedSaleId = sale.id!,
      ),
    );

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Delete this sale permanently?'), findsOneWidget);
    expect(deletedSaleId, isEmpty);

    await tester.tap(find.text('Delete sale'));
    await tester.pumpAndSettle();

    expect(deletedSaleId, 'sale-123');
    expect(find.text('Sale deleted.'), findsOneWidget);
  });

  testWidgets('edit form is prefilled from an existing sale', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PostSalePlaceholder(
          initialSale: buildSale(
            photoUrls: const ['https://example.com/photo.jpg'],
          ),
          onSalePosted: (_, _) async {},
        ),
      ),
    );

    expect(find.text('Edit sale'), findsOneWidget);
    expect(find.text('Featured photo'), findsOneWidget);
    expect(find.text('Replace'), findsNothing);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Test moving sale'), findsOneWidget);
    expect(find.text('Moving Sale'), findsOneWidget);
    expect(find.text('Furniture'), findsOneWidget);
  });

  testWidgets('multi-day edit keeps daily hours convenient', (tester) async {
    final firstDay = DateTime.now().add(const Duration(days: 2));
    final secondDay = firstDay.add(const Duration(days: 1));
    await tester.pumpWidget(
      MaterialApp(
        home: PostSalePlaceholder(
          initialSale: buildSale(
            photoUrls: const ['https://example.com/photo.jpg'],
            schedule: [
              SaleDayHours(
                startsAt: DateTime(
                  firstDay.year,
                  firstDay.month,
                  firstDay.day,
                  8,
                ),
                endsAt: DateTime(
                  firstDay.year,
                  firstDay.month,
                  firstDay.day,
                  16,
                ),
              ),
              SaleDayHours(
                startsAt: DateTime(
                  secondDay.year,
                  secondDay.month,
                  secondDay.day,
                  9,
                ),
                endsAt: DateTime(
                  secondDay.year,
                  secondDay.month,
                  secondDay.day,
                  13,
                ),
              ),
            ],
          ),
          onSalePosted: (_, _) async {},
        ),
      ),
    );

    for (var step = 0; step < 3; step++) {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    expect(find.text('Sale dates'), findsOneWidget);
    expect(find.text('Daily hours'), findsOneWidget);
    expect(
      find.textContaining("The first day's hours are copied to every day"),
      findsOneWidget,
    );
    expect(find.text('Opens'), findsNWidgets(2));
    expect(find.text('Closes'), findsNWidgets(2));
    expect(find.text('9:00 AM'), findsOneWidget);
    expect(find.text('1:00 PM'), findsOneWidget);
  });
}
