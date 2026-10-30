import 'package:buymour2/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _start = DateTime(2026, 11, 7, 8);

Sale permitSale({
  String id = 'permit-mckinney-GSALE2026-10-00960',
  List<String> photoUrls = const [],
  SaleSource? source = const SaleSource(
    name: 'City of McKinney',
    permit: 'GSALE2026-10-00960',
    items: ['Kitchen', 'Decor', 'Toys'],
  ),
  DateTime? startsAt,
}) {
  final start = startsAt ?? _start;
  return Sale(
    id: id,
    title: 'Garage sale on Corral Creek Dr',
    address: '3500 Corral Creek Dr, McKinney, TX 75070',
    time: 'Nov 7 · 8 AM–12 PM',
    description: 'On the permit: kitchen, decor, toys.',
    categories: const ['Baby/kids', 'Household'],
    color: buymourGreen,
    pinAlignment: Alignment.center,
    latitude: 33.2,
    longitude: -96.7,
    startsAt: start,
    endsAt: start.add(const Duration(hours: 4)),
    photoUrls: photoUrls,
    source: source,
  );
}

void main() {
  test('imported sales read their source from Firestore', () {
    final start = DateTime.utc(2026, 11, 7, 14);
    final sale = Sale.fromMap({
      'title': 'Garage sale on Corral Creek Dr',
      'address': '3500 Corral Creek Dr, McKinney, TX 75070',
      'timeLabel': 'Nov 7 · 8 AM–12 PM',
      'description': 'On the permit: kitchen, decor, toys.',
      'categories': ['Household'],
      'startsAt': Timestamp.fromDate(start),
      'endsAt': Timestamp.fromDate(start.add(const Duration(hours: 4))),
      'ownerId': null,
      'source': {
        'city': 'mckinney',
        'name': 'City of McKinney',
        'permit': 'GSALE2026-10-00960',
        'items': ['Kitchen', 'Decor', 'Toys'],
        'postUrl': 'https://www.facebook.com/groups/1/posts/2',
      },
    });
    expect(sale.ownerId, isNull);
    expect(sale.source!.name, 'City of McKinney');
    expect(sale.source!.items, ['Kitchen', 'Decor', 'Toys']);
    expect(sale.source!.postUrl, 'https://www.facebook.com/groups/1/posts/2');
    expect(SaleSource.fromMap(null), isNull);
    expect(SaleSource.fromMap({'name': ' '}), isNull);
    expect(
      SaleSource.fromMap({'name': 'X', 'postUrl': 'not a link'})!.postUrl,
      isNull,
    );
  });

  test('on the same day, sales with photos come first', () {
    final imported = permitSale(id: 'imported');
    final posted = permitSale(
      id: 'posted',
      source: null,
      photoUrls: const ['https://example.com/couch.jpg'],
      startsAt: _start.add(const Duration(hours: 2)),
    );
    final tomorrow = permitSale(
      id: 'tomorrow',
      source: null,
      photoUrls: const ['https://example.com/lamp.jpg'],
      startsAt: _start.add(const Duration(days: 1)),
    );
    final sales = [tomorrow, imported, posted]..sort(compareSalesForShoppers);
    expect(sales.map((sale) => sale.id), ['posted', 'imported', 'tomorrow']);
  });

  testWidgets('imported sales show item drawings instead of photos', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 220,
              height: 160,
              child: SaleNoPhotoArt(sale: permitSale()),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Kitchen'), findsOneWidget);
    expect(find.text('Toys'), findsOneWidget);
    expect(find.byIcon(Icons.restaurant_outlined), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'No photos. Items on the permit: Kitchen, Decor, Toys',
      ),
      findsOneWidget,
    );
  });

  testWidgets('small drawings drop the labels', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 82,
            height: 82,
            child: SaleNoPhotoArt(sale: permitSale()),
          ),
        ),
      ),
    );
    expect(find.text('Kitchen'), findsNothing);
    expect(find.byIcon(Icons.restaurant_outlined), findsOneWidget);
  });

  testWidgets('imported sale pages say where they came from', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: SaleDetailScreen(sale: permitSale())),
    );
    expect(
      find.text('From City of McKinney garage sale permits'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('claim-permit-sale')),
      200,
    );
    expect(find.text('Is this your sale?'), findsOneWidget);
    expect(find.byKey(const Key('open-host-post')), findsNothing);
  });

  testWidgets('a host post link shows a button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SaleDetailScreen(
          sale: permitSale(
            source: const SaleSource(
              name: 'City of Arlington',
              permit: 'GS26-001',
              postUrl: 'https://www.facebook.com/groups/1/posts/2',
            ),
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('open-host-post')),
      200,
    );
    expect(find.text("See the host's post and photos"), findsOneWidget);
  });

  testWidgets('permits without hours say so instead of showing times', (
    tester,
  ) async {
    final sale = Sale(
      id: 'permit-arlington-GS26-001',
      title: 'Garage sale on Marilyn Lane',
      address: '2211 Marilyn Lane, Arlington, TX',
      time: 'Oct 30–Nov 1 · Hours not listed',
      description: 'On the permit: clothing, electronics.',
      categories: const ['Clothing'],
      color: buymourGreen,
      pinAlignment: Alignment.center,
      latitude: 32.7,
      longitude: -97.1,
      startsAt: DateTime(2026, 10, 30, 7),
      endsAt: DateTime(2026, 11, 1, 18),
      schedule: [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 30, 7),
          endsAt: DateTime(2026, 10, 30, 18),
        ),
      ],
      source: const SaleSource(
        name: 'City of Arlington',
        permit: 'GS26-001',
        hoursListed: false,
      ),
    );
    expect(sale.shownSchedule, isEmpty);
    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));
    expect(find.text('Oct 30–Nov 1 · Hours not listed'), findsOneWidget);
    expect(find.textContaining('7:00'), findsNothing);
  });

  testWidgets('sales hosts post look the same as before', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: SaleDetailScreen(sale: permitSale(source: null))),
    );
    expect(find.textContaining('garage sale permits'), findsNothing);
    expect(find.byKey(const Key('claim-permit-sale')), findsNothing);
  });
}
