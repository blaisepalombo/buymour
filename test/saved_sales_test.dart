import 'dart:async';

import 'package:buymour2/accounts.dart';
import 'package:buymour2/main.dart';
import 'package:buymour2/saved_sales.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSavedSalesStore implements SavedSalesStore {
  final saves = <String, Set<String>>{};
  final _controllers = <String, StreamController<Set<String>>>{};
  bool failWrites = false;

  StreamController<Set<String>> _controller(String uid) => _controllers
      .putIfAbsent(uid, () => StreamController<Set<String>>.broadcast());

  void _emit(String uid) => _controller(uid).add({...?saves[uid]});

  @override
  Stream<Set<String>> watch(String uid) {
    scheduleMicrotask(() => _emit(uid));
    return _controller(uid).stream;
  }

  @override
  Future<void> save(String uid, String saleId) async {
    if (failWrites) throw StateError('offline');
    saves.putIfAbsent(uid, () => {}).add(saleId);
    _emit(uid);
  }

  @override
  Future<void> remove(String uid, String saleId) async {
    if (failWrites) throw StateError('offline');
    saves[uid]?.remove(saleId);
    _emit(uid);
  }
}

const guest = AccountUser(uid: 'guest-1', isAnonymous: true);
const member = AccountUser(
  uid: 'member-1',
  isAnonymous: false,
  emailVerified: true,
);

Sale sale(String id, {DateTime? startsAt, List<String> photoUrls = const []}) {
  final start = startsAt ?? DateTime.now().add(const Duration(days: 1));
  return Sale(
    id: id,
    title: 'Sale $id',
    address: '123 Main St, McKinney, TX',
    time: 'Sat 8 AM–2 PM',
    description: 'Tools and toys.',
    categories: const ['Tools'],
    color: buymourGreen,
    pinAlignment: Alignment.center,
    latitude: 33.2,
    longitude: -96.7,
    startsAt: start,
    endsAt: start.add(const Duration(hours: 6)),
    photoUrls: photoUrls,
  );
}

void main() {
  test('saving and unsaving', () async {
    final store = FakeSavedSalesStore();
    final saved = SavedSales(store)..follow(guest);
    await pumpEventQueue();

    expect(await saved.toggle('a'), isTrue);
    expect(saved.isSaved('a'), isTrue);
    expect(store.saves['guest-1'], {'a'});

    expect(await saved.toggle('a'), isFalse);
    expect(saved.isSaved('a'), isFalse);
    expect(store.saves['guest-1'], isEmpty);
  });

  test('a failed save puts the heart back', () async {
    final store = FakeSavedSalesStore()..failWrites = true;
    final saved = SavedSales(store)..follow(guest);
    await pumpEventQueue();

    final result = saved.toggle('a');
    // The heart fills right away, before the write finishes.
    expect(saved.isSaved('a'), isTrue);
    await expectLater(result, throwsStateError);
    expect(saved.isSaved('a'), isFalse);
  });

  test(
    'a guest who signs in to an existing account keeps their saves',
    () async {
      final store = FakeSavedSalesStore()..saves['member-1'] = {'older'};
      final saved = SavedSales(store)..follow(guest);
      await pumpEventQueue();
      await saved.toggle('a');

      saved.follow(member);
      await pumpEventQueue();
      expect(saved.ids, {'a', 'older'});
      expect(store.saves['member-1'], {'a', 'older'});
    },
  );

  test('signing out starts a fresh guest list', () async {
    final store = FakeSavedSalesStore()..saves['member-1'] = {'a'};
    final saved = SavedSales(store)..follow(member);
    await pumpEventQueue();
    expect(saved.ids, {'a'});

    saved.follow(const AccountUser(uid: 'guest-2', isAnonymous: true));
    await pumpEventQueue();
    expect(saved.ids, isEmpty);
    expect(store.saves['guest-2'], isNull);
  });

  test('only a guest gets the account nudge, and only once', () {
    final guestSaves = SavedSales(FakeSavedSalesStore())..follow(guest);
    expect(guestSaves.takeGuestNudge(), isTrue);
    expect(guestSaves.takeGuestNudge(), isFalse);

    final memberSaves = SavedSales(FakeSavedSalesStore())..follow(member);
    expect(memberSaves.takeGuestNudge(), isFalse);
  });

  testWidgets('Save saves a sale and says so', (tester) async {
    final saved = SavedSales(FakeSavedSalesStore())..follow(member);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SaveSaleButton(saleId: 'a', savedSales: saved),
          ),
        ),
      ),
    );
    await tester.pump();
    final heart = find.byKey(const Key('save-sale-a'));
    expect(find.byIcon(Icons.bookmark_border_sharp), findsOneWidget);
    expect(
      tester.getSemantics(heart),
      matchesSemantics(
        label: 'Save sale',
        isButton: true,
        hasToggledState: true,
        isToggled: false,
        hasTapAction: true,
      ),
    );

    await tester.tap(heart);
    await tester.pump();
    expect(find.byIcon(Icons.bookmark_sharp), findsOneWidget);
    expect(find.text('Saved to My sales'), findsOneWidget);
    expect(
      tester.getSemantics(heart),
      matchesSemantics(
        label: 'Save sale',
        isButton: true,
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );

    // No Undo button: tapping Save again is the undo.
    expect(find.text('Undo'), findsNothing);
    await tester.tap(heart);
    await tester.pumpAndSettle();
    expect(saved.isSaved('a'), isFalse);
    expect(find.byIcon(Icons.bookmark_border_sharp), findsOneWidget);
    expect(find.text('Removed from saved'), findsOneWidget);
  });

  testWidgets('a guest’s first save asks once about an account', (
    tester,
  ) async {
    var stored = false;
    final saved = SavedSales(FakeSavedSalesStore())
      ..onGuestNudgeShown = (() => stored = true)
      ..follow(guest);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SaveSaleButton(saleId: 'a', savedSales: saved),
              SaveSaleButton(saleId: 'b', savedSales: saved),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('save-sale-a')));
    await tester.pumpAndSettle();
    // The sale is saved before they answer, and the answer is remembered.
    expect(find.byKey(const Key('save-account-offer')), findsOneWidget);
    expect(saved.isSaved('a'), isTrue);
    expect(stored, isTrue);
    expect(find.text('Sign in'), findsOneWidget);

    await tester.tap(find.text('No thanks'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('save-account-offer')), findsNothing);
    expect(saved.isSaved('a'), isTrue);

    // The next save just says so.
    await tester.tap(find.byKey(const Key('save-sale-b')));
    await tester.pump();
    expect(find.byKey(const Key('save-account-offer')), findsNothing);
    expect(find.text('Saved to My sales'), findsOneWidget);
  });

  test('a device that already asked doesn’t ask again', () {
    final saved = SavedSales(FakeSavedSalesStore())
      ..guestNudgeShown = true
      ..follow(guest);
    expect(saved.takeGuestNudge(), isFalse);
  });

  test('creating an account keeps the same saves', () async {
    final store = FakeSavedSalesStore();
    final saved = SavedSales(store)..follow(guest);
    await pumpEventQueue();
    await saved.toggle('a');

    // Creating an account links it to the guest, so the ID stays the same.
    saved.follow(
      const AccountUser(
        uid: 'guest-1',
        isAnonymous: false,
        emailVerified: true,
      ),
    );
    await pumpEventQueue();
    expect(saved.ids, {'a'});
    expect(store.saves['guest-1'], {'a'});
  });
  Widget mySales({
    List<Sale> sales = const [],
    List<Sale> savedSales = const [],
    bool hasSavedSales = false,
    ShopperFilters savedFilters = const ShopperFilters(),
    VoidCallback? onClearSavedFilters,
  }) => MaterialApp(
    home: MyListingsScreen(
      sales: sales,
      savedSales: savedSales,
      hasSavedSales: hasSavedSales,
      savedFilters: savedFilters,
      onSavedFiltersChanged: (_) {},
      onOpenSavedFilters: () {},
      onClearSavedFilters: onClearSavedFilters,
      isLoading: false,
      isOffline: false,
      error: null,
      onRetry: () {},
      onEdit: (_) async {},
      onEnd: (_) async {},
      onDelete: (_) async {},
      onCreateSale: () {},
    ),
  );

  testWidgets('My sales opens on Saved for shoppers', (tester) async {
    await tester.pumpWidget(mySales());
    expect(find.text('No saved sales yet'), findsOneWidget);

    await tester.tap(find.text('Posted'));
    await tester.pumpAndSettle();
    expect(find.text('You have no listings yet'), findsOneWidget);
  });

  testWidgets('My sales opens on Posted for hosts', (tester) async {
    final posted = sale('mine');
    await tester.pumpWidget(mySales(sales: [posted]));
    expect(find.text('Published sales'), findsOneWidget);
  });

  testWidgets('saved sales list the upcoming ones it is given', (tester) async {
    await tester.pumpWidget(
      mySales(savedSales: [sale('soon'), sale('later')], hasSavedSales: true),
    );
    expect(find.byKey(const Key('saved-sale-soon')), findsOneWidget);
    expect(find.byKey(const Key('saved-sale-later')), findsOneWidget);
    expect(find.byKey(const Key('sales-filter-button')), findsOneWidget);
  });

  testWidgets('when filters hide every saved sale, it says so', (tester) async {
    var cleared = false;
    await tester.pumpWidget(
      mySales(
        hasSavedSales: true,
        savedFilters: const ShopperFilters(date: SaleDateFilter.today),
        onClearSavedFilters: () => cleared = true,
      ),
    );
    expect(find.text('No saved sales match'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    expect(cleared, isTrue);
  });

  testWidgets('no "Any date" chip; tapping the chosen day clears it', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ShopperFilterSheet(
            initialFilters: ShopperFilters(),
            saleTypes: [],
            categories: [],
            showDistance: false,
          ),
        ),
      ),
    );
    expect(find.text('Any date'), findsNothing);
    final today = find.byKey(const Key('date-filter-today'));
    bool selected() => tester.widget<ChoiceChip>(today).selected;
    expect(selected(), isFalse);
    await tester.tap(today);
    await tester.pump();
    expect(selected(), isTrue);
    await tester.tap(today);
    await tester.pump();
    expect(selected(), isFalse);
  });

  test('saved sales ignore distance when counting filters', () {
    const filters = ShopperFilters();
    expect(filters.withoutDistance().activeCount, 1);
    expect(filters.withDistance(defaultShopperDistanceMiles).activeCount, 0);
  });

  testWidgets('without a location, Sales asks where you are shopping', (
    tester,
  ) async {
    var usedLocation = false;
    var enteredLocation = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SalesListScreen(
          sales: const [],
          hasUpcomingSales: true,
          isLoading: false,
          isOffline: false,
          error: null,
          onRetry: () {},
          locationNeeded: LocationNeededState(
            onUseMyLocation: () => usedLocation = true,
            onEnterLocation: () => enteredLocation = true,
          ),
        ),
      ),
    );
    expect(find.text('Where are you shopping?'), findsOneWidget);
    await tester.tap(find.text('Use my location'));
    await tester.tap(find.text('Enter a location'));
    expect(usedLocation, isTrue);
    expect(enteredLocation, isTrue);
  });

  test('the Posted filter keeps only recently posted sales', () {
    final now = DateTime(2026, 11, 5, 12);
    Sale postedAgo(String id, Duration ago) => Sale(
      id: id,
      title: 'Sale $id',
      address: '123 Main St, McKinney, TX',
      time: 'Sat',
      description: 'Tools.',
      categories: const ['Tools'],
      color: buymourGreen,
      pinAlignment: Alignment.center,
      latitude: 33.2,
      longitude: -96.7,
      startsAt: now.add(const Duration(days: 1)),
      endsAt: now.add(const Duration(days: 1, hours: 6)),
      createdAt: now.subtract(ago),
    );
    final sales = [
      postedAgo('hour', const Duration(hours: 1)),
      postedAgo('two-days', const Duration(days: 2)),
      postedAgo('five-days', const Duration(days: 5)),
      postedAgo('month', const Duration(days: 30)),
    ];
    List<String> ids(PostedFilter posted) => filterSales(
      sales,
      ShopperFilters(posted: posted, maxDistanceMiles: null),
      now: now,
    ).map((sale) => sale.id!).toList();

    expect(ids(PostedFilter.any), ['hour', 'two-days', 'five-days', 'month']);
    expect(ids(PostedFilter.day), ['hour']);
    expect(ids(PostedFilter.threeDays), ['hour', 'two-days']);
    expect(ids(PostedFilter.week), ['hour', 'two-days', 'five-days']);
    expect(const ShopperFilters(posted: PostedFilter.week).activeCount, 1);
  });

  Widget chips(ShopperFilters filters) => MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 393,
        child: SalesListScreen(
          sales: [sale('a')],
          hasUpcomingSales: true,
          filters: filters,
          onFiltersChanged: (_) {},
          onClearFilters: () {},
          onOpenFilters: () {},
          isLoading: false,
          isOffline: false,
          error: null,
          onRetry: () {},
        ),
      ),
    ),
  );

  testWidgets('one filter has no Clear all; two or more do', (tester) async {
    await tester.pumpWidget(
      chips(const ShopperFilters(date: SaleDateFilter.today)),
    );
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Clear all'), findsNothing);

    await tester.pumpWidget(
      chips(
        const ShopperFilters(
          date: SaleDateFilter.today,
          posted: PostedFilter.week,
        ),
      ),
    );
    expect(find.text('Posted last week'), findsOneWidget);
    // It may sit past the faded edge, one swipe away.
    expect(find.text('Clear all', skipOffstage: false), findsOneWidget);
  });

  testWidgets('the filter button has no count badge on Sales', (tester) async {
    await tester.pumpWidget(
      chips(const ShopperFilters(date: SaleDateFilter.today)),
    );
    final badge = tester.widget<Badge>(
      find.ancestor(
        of: find.byKey(const Key('sales-filter-button')),
        matching: find.byType(Badge),
      ),
    );
    expect(badge.isLabelVisible, isFalse);
  });

  testWidgets('a labeled Save says Save, then Saved', (tester) async {
    final saved = SavedSales(FakeSavedSalesStore())..follow(member);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SaveSaleButton(saleId: 'a', labeled: true, savedSales: saved),
        ),
      ),
    );
    expect(find.text('Save'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-sale-a')));
    await tester.pump();
    expect(find.text('Saved'), findsOneWidget);
  });
}
