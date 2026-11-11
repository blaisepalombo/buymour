// "I'll add the address / hours later" on sales and drafts.
import 'package:buymour2/main.dart';
import 'package:buymour2/post_import.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> laterSaleData({
  bool addressLater = true,
  bool hoursLater = true,
}) => {
  'title': 'Estate sale',
  'address': 'Stonebridge Ranch, McKinney, TX',
  'timeLabel': 'Nov 14–Nov 15, 2026 · Hours coming soon',
  'description': 'A whole house of furniture and tools.',
  'categories': ['Furniture'],
  'type': 'Estate sale',
  'status': 'active',
  'startsAt': Timestamp.fromDate(DateTime(2026, 11, 14)),
  'endsAt': Timestamp.fromDate(DateTime(2026, 11, 15, 23, 59)),
  'schedule': [
    {
      'startsAt': Timestamp.fromDate(DateTime(2026, 11, 14)),
      'endsAt': Timestamp.fromDate(DateTime(2026, 11, 14, 23, 59)),
    },
    {
      'startsAt': Timestamp.fromDate(DateTime(2026, 11, 15)),
      'endsAt': Timestamp.fromDate(DateTime(2026, 11, 15, 23, 59)),
    },
  ],
  'ownerId': 'owner-1',
  'pinX': 0,
  'pinY': 0,
  'latitude': 33.2,
  'longitude': -96.6,
  'photoUrls': ['https://example.com/photo.jpg'],
  'addressLater': addressLater,
  'hoursLater': hoursLater,
};

void main() {
  test('a sale reads and writes both flags', () {
    final sale = Sale.fromMap(laterSaleData(), id: 'later');
    expect(sale.addressLater, isTrue);
    expect(sale.hoursLater, isTrue);
    expect(sale.displayAddress, contains('Exact address coming soon'));
    // Whole-day windows aren't real hours, so shoppers see the label.
    expect(sale.shownSchedule, isEmpty);
    expect(sale.effectiveSchedule, hasLength(2));

    final written = sale.toFirestore('owner-1');
    expect(written['addressLater'], isTrue);
    expect(written['hoursLater'], isTrue);

    final plain = Sale.fromMap(
      laterSaleData(addressLater: false, hoursLater: false),
    );
    // Always written, so unticking a box clears it on an update.
    expect(plain.toFirestore('owner-1')['addressLater'], isFalse);
    expect(plain.shownSchedule, hasLength(2));
    expect(plain.displayAddress, isNot(contains('coming soon')));
  });

  test('older sales without the fields read as known', () {
    final data = laterSaleData()
      ..remove('addressLater')
      ..remove('hoursLater');
    final sale = Sale.fromMap(data);
    expect(sale.addressLater, isFalse);
    expect(sale.hoursLater, isFalse);
  });

  test('the dates label says the hours are coming', () {
    expect(
      formatSaleDatesHoursLater([
        SaleDayHours(
          startsAt: DateTime(2026, 11, 14),
          endsAt: DateTime(2026, 11, 14, 23, 59),
        ),
      ]),
      'Sat, Nov 14, 2026 · Hours coming soon',
    );
    expect(
      formatSaleDatesHoursLater([
        SaleDayHours(
          startsAt: DateTime(2026, 11, 14),
          endsAt: DateTime(2026, 11, 14, 23, 59),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 11, 15),
          endsAt: DateTime(2026, 11, 15, 23, 59),
        ),
      ]),
      'Nov 14–Nov 15, 2026 · Hours coming soon',
    );
  });

  test('an area needs a pin, with its own messages', () {
    String? message(String address, {required bool hasLocation}) =>
        postingValidationMessage(
          step: 2,
          photoCount: 1,
          title: 'Estate sale',
          description: 'A whole house of things.',
          categoryCount: 1,
          address: address,
          hasLocation: hasLocation,
          startsAt: null,
          endsAt: null,
          now: DateTime(2026, 11, 10),
          addressLater: true,
        );
    expect(
      message('TX', hasLocation: false),
      'Enter the city or neighborhood.',
    );
    expect(
      message('McKinney, TX', hasLocation: false),
      'Choose the area from the suggestions or place the pin.',
    );
    expect(message('McKinney, TX', hasLocation: true), isNull);
  });

  test('two sales in the same area are not flagged as duplicates', () {
    final first = Sale.fromMap(laterSaleData(), id: 'a');
    final second = Sale.fromMap(
      laterSaleData()..['title'] = 'Moving sale',
      id: 'b',
    );
    expect(potentialDuplicateReason(first, second), isNull);
  });

  test('a draft keeps both flags', () {
    final draft = SaleDraft(
      updatedAt: DateTime(2026, 11, 10),
      currentStep: 2,
      title: 'Estate sale',
      address: 'McKinney, TX',
      description: '',
      saleType: 'Estate sale',
      selectedCategories: const [],
      customCategories: const [],
      photos: const [],
      schedule: const [],
      hasCustomizedDailyHours: false,
      addressLater: true,
      hoursLater: true,
    );
    final restored = SaleDraft.fromMap(draft.toMap());
    expect(restored.addressLater, isTrue);
    expect(restored.hoursLater, isTrue);
  });

  test('the importer fills an area and whole days', () {
    final result = PostImportResult.fromJson({
      'isSale': true,
      'title': 'Estate sale',
      'address': '',
      'area': 'Stonebridge Ranch, McKinney, TX',
      'addressLater': true,
      'hoursLater': true,
      'days': [
        {'date': '2026-11-14', 'start': '', 'end': ''},
        {'date': '2026-11-15', 'start': '', 'end': ''},
      ],
    });
    final draft = result.toDraft(const []);
    expect(draft.address, 'Stonebridge Ranch, McKinney, TX');
    expect(draft.addressLater, isTrue);
    expect(draft.hoursLater, isTrue);
    expect(draft.startDate, DateTime(2026, 11, 14));
    expect(draft.endDate, DateTime(2026, 11, 15));
    expect(draft.schedule.last.endsAt, DateTime(2026, 11, 15, 23, 59));
    expect(draft.hasCustomizedDailyHours, isFalse);
  });

  testWidgets('the later box is a labeled checkbox', (tester) async {
    var checked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => LaterCheckbox(
              value: checked,
              title: "I'll add the hours later",
              subtitle: 'For sales that share their hours closer to the day.',
              onChanged: (value) => setState(() => checked = value),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text("I'll add the hours later"));
    await tester.pump();
    expect(checked, isTrue);
    expect(
      tester.getSemantics(find.byType(CheckboxListTile)),
      isSemantics(
        label:
            "I'll add the hours later\nFor sales that share their hours closer to the day.",
        hasCheckedState: true,
        isChecked: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('an imported area gets its pin placed automatically', (
    tester,
  ) async {
    String? lookedUp;
    await tester.pumpWidget(
      MaterialApp(
        home: PostSalePlaceholder(
          initialDraft: SaleDraft(
            updatedAt: DateTime(2026, 11, 10),
            currentStep: 2,
            title: 'Estate sale',
            address: 'Stonebridge Ranch, McKinney, TX',
            description: 'A whole house of things.',
            saleType: 'Estate sale',
            selectedCategories: const ['Furniture'],
            customCategories: const [],
            photos: const [],
            schedule: const [],
            hasCustomizedDailyHours: false,
            addressLater: true,
          ),
          findTypedAddress: (address) {
            lookedUp = address;
            return Future<({double latitude, double longitude})?>.value((
              latitude: 33.18,
              longitude: -96.68,
            ));
          },
          onSalePosted: (_, _) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(lookedUp, 'Stonebridge Ranch, McKinney, TX');
    expect(find.text('Pin placed automatically'), findsOneWidget);
    expect(find.text('City or neighborhood'), findsOneWidget);
  });

  testWidgets('the sale page pins its actions and shows a small map', (
    tester,
  ) async {
    final sale = Sale.fromMap(
      laterSaleData(addressLater: false, hoursLater: false),
      id: 'pinned',
    );
    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));
    final bar = find.byKey(const Key('sale-action-bar'));
    expect(bar, findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.text('Get directions')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: bar,
        matching: find.byKey(const Key('save-sale-pinned')),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('sale-map-preview')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('sale-map-preview')), findsOneWidget);
  });

  testWidgets('with the address to come, the bar only offers Save', (
    tester,
  ) async {
    final sale = Sale.fromMap(laterSaleData(), id: 'later');
    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));
    expect(find.text('Get directions'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('sale-action-bar')),
        matching: find.text('Save'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping the small map opens a map that can be closed', (
    tester,
  ) async {
    final sale = Sale.fromMap(
      laterSaleData(addressLater: false, hoursLater: false),
      id: 'popup',
    );
    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));
    final preview = find.byKey(const Key('open-sale-map'));
    await tester.scrollUntilVisible(
      preview,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sale-map-popup')), findsOneWidget);
    // Only the pop-up offers directions while it's open.
    expect(find.text('Get directions').hitTestable(), findsOneWidget);

    await tester.tap(find.byKey(const Key('close-sale-map')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sale-map-popup')), findsNothing);
  });
}
