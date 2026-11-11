import 'package:buymour2/main.dart';
import 'package:buymour2/place_names.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

Map<String, dynamic> saleData({DateTime? startsAt, DateTime? endsAt}) {
  return {
    'title': 'Neighborhood sale',
    'address': '123 Main Street',
    'timeLabel': 'Oct 10 · 8:00 AM–2:00 PM',
    'description': 'Furniture, tools, and household items.',
    'categories': ['Furniture', 'Tools'],
    'type': 'Garage sale',
    'status': 'active',
    'startsAt': Timestamp.fromDate(startsAt ?? DateTime(2026, 10, 10, 8)),
    'endsAt': Timestamp.fromDate(endsAt ?? DateTime(2026, 10, 10, 14)),
    'ownerId': 'owner-1',
    'pinX': 0.25,
    'pinY': -0.5,
    'latitude': 40.7608,
    'longitude': -111.8910,
    'photoUrls': ['https://example.com/photo.jpg'],
  };
}

Sale sampleSale({
  String id = 'sale-1',
  String title = 'Neighborhood sale',
  String address = '123 Main Street',
  String description = 'Furniture, tools, and household items.',
  String type = 'Garage sale',
  List<String> categories = const ['Furniture', 'Tools'],
  DateTime? startsAt,
  DateTime? endsAt,
  String status = 'active',
  double? latitude = 40.7608,
  double? longitude = -111.8910,
  List<SaleDayHours> schedule = const [],
  String unit = '',
}) {
  return Sale(
    id: id,
    title: title,
    address: address,
    unit: unit,
    time: 'Oct 10 · 8:00 AM–2:00 PM',
    description: description,
    categories: categories,
    color: const Color(0xFF6C4CF1),
    pinAlignment: const Alignment(0.25, -0.5),
    latitude: latitude,
    longitude: longitude,
    startsAt: startsAt ?? DateTime(2026, 10, 10, 8),
    endsAt: endsAt ?? DateTime(2026, 10, 10, 14),
    status: status,
    type: type,
    ownerId: 'owner-1',
    photoUrls: const ['https://example.com/photo.jpg'],
    schedule: schedule,
  );
}

void main() {
  group('Duplicate sale detection', () {
    test('matches the same source link while ignoring tracking parameters', () {
      final candidate = sampleSale(
        id: 'candidate',
        description:
            'Imported listing\n\nOriginal post: https://www.facebook.com/share/p/abc123/?mibextid=wwXIfr',
      );
      final existing = sampleSale(
        id: 'existing',
        description:
            'Imported earlier\n\nOriginal post: https://www.facebook.com/share/p/abc123',
      );

      expect(
        potentialDuplicateReason(candidate, existing),
        'It uses the same original listing link.',
      );
    });

    test('matches normalized addresses when dates overlap', () {
      final candidate = sampleSale(
        id: 'candidate',
        address: '255 E Main Street, Rexburg, ID 83440, USA',
      );
      final existing = sampleSale(
        id: 'existing',
        address: '255 E. Main St., Rexburg, ID 83440',
      );

      expect(
        potentialDuplicateReason(candidate, existing),
        'It has the same address and overlapping sale dates.',
      );
    });

    test('allows the same address on a different weekend', () {
      final candidate = sampleSale(
        id: 'candidate',
        startsAt: DateTime(2026, 10, 17, 8),
        endsAt: DateTime(2026, 10, 18, 14),
      );
      final existing = sampleSale(
        id: 'existing',
        startsAt: DateTime(2026, 10, 10, 8),
        endsAt: DateTime(2026, 10, 10, 14),
      );

      expect(potentialDuplicateReason(candidate, existing), isNull);
    });

    test('matches a specific title but ignores generic titles', () {
      final specificCandidate = sampleSale(
        id: 'candidate',
        title: 'Family and Friends Huge Vintage Estate Sale',
        address: '100 First Street',
      );
      final specificExisting = sampleSale(
        id: 'existing',
        title: 'Family and Friends Huge Vintage Estate Sale',
        address: '200 Second Street',
      );
      expect(
        potentialDuplicateReason(specificCandidate, specificExisting),
        'It has the same title and overlapping sale dates.',
      );

      final genericCandidate = sampleSale(
        id: 'candidate-2',
        title: 'Garage sale',
        address: '300 Third Street',
      );
      final genericExisting = sampleSale(
        id: 'existing-2',
        title: 'Garage sale',
        address: '400 Fourth Street',
      );
      expect(
        potentialDuplicateReason(genericCandidate, genericExisting),
        isNull,
      );
    });
  });

  group('Shopper filters', () {
    final now = DateTime(2026, 10, 13, 10);
    final localGarageSale = sampleSale(
      startsAt: DateTime(2026, 10, 13, 8),
      endsAt: DateTime(2026, 10, 13, 14),
    );
    final weekendEstateSale = sampleSale(
      id: 'sale-2',
      type: 'Estate sale',
      categories: const ['Clothing'],
      latitude: 43.8231,
      longitude: -111.7924,
      startsAt: DateTime(2026, 10, 17, 9),
      endsAt: DateTime(2026, 10, 18, 15),
      schedule: [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 17, 9),
          endsAt: DateTime(2026, 10, 17, 15),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 18, 9),
          endsAt: DateTime(2026, 10, 18, 15),
        ),
      ],
    );
    final sales = [localGarageSale, weekendEstateSale];

    test('filters by sale type and item category', () {
      expect(
        filterSales(
          sales,
          const ShopperFilters(saleTypes: {'Estate sale'}),
          now: now,
        ).map((sale) => sale.id),
        ['sale-2'],
      );
      expect(
        filterSales(
          sales,
          const ShopperFilters(categories: {'Furniture'}),
          now: now,
        ).map((sale) => sale.id),
        ['sale-1'],
      );
    });

    test('filters today and this weekend using the daily schedule', () {
      expect(
        filterSales(
          sales,
          const ShopperFilters(date: SaleDateFilter.today),
          now: now,
        ).map((sale) => sale.id),
        ['sale-1'],
      );
      expect(
        filterSales(
          sales,
          const ShopperFilters(date: SaleDateFilter.thisWeekend),
          now: now,
        ).map((sale) => sale.id),
        ['sale-2'],
      );
    });

    test('distance waits for a location, then uses miles', () {
      const saltLakeCity = LatLng(40.7608, -111.8910);
      // No location yet: every sale shows instead of none.
      expect(
        filterSales(
          sales,
          const ShopperFilters(maxDistanceMiles: 10),
          now: now,
        ),
        hasLength(sales.length),
      );
      expect(
        filterSales(
          sales,
          const ShopperFilters(maxDistanceMiles: 10),
          now: now,
          shopperLocation: saltLakeCity,
        ).map((sale) => sale.id),
        ['sale-1'],
      );
    });

    test('sales far away are hidden by default', () {
      const nashville = LatLng(36.1627, -86.7816);
      expect(
        filterSales(
          sales,
          const ShopperFilters(),
          now: now,
          shopperLocation: nashville,
        ),
        isEmpty,
      );
      expect(
        filterSales(
          sales,
          const ShopperFilters().withoutDistance(),
          now: now,
          shopperLocation: nashville,
        ),
        hasLength(sales.length),
      );
    });

    test('active filter count reflects each selected value', () {
      const filters = ShopperFilters(
        saleTypes: {'Garage sale', 'Estate sale'},
        categories: {'Furniture'},
        date: SaleDateFilter.tomorrow,
        maxDistanceMiles: 25,
      );

      expect(filters.activeCount, 5);
      expect(filters.withDistance(defaultShopperDistanceMiles).activeCount, 4);
      // The default distance isn't a filter the shopper turned on.
      expect(const ShopperFilters().isEmpty, isTrue);
      expect(const ShopperFilters().withoutDistance().activeCount, 1);
    });

    test('city labels use state codes', () {
      expect(formatCityLabel('Rexburg', 'Idaho'), 'Rexburg, ID');
      expect(formatCityLabel('Gilbert', 'AZ'), 'Gilbert, AZ');
      expect(formatCityLabel('Nashville', null), 'Nashville');
      expect(formatCityLabel(null, 'Idaho'), isNull);
      expect(formatCityLabel('  ', 'Idaho'), isNull);
    });

    test('pin addresses read like a typed address', () {
      expect(
        formatStreetAddress(
          street: '50 W Main St',
          city: 'Rexburg',
          state: 'Idaho',
          postalCode: '83440',
        ),
        '50 W Main St, Rexburg, ID 83440',
      );
      expect(
        formatStreetAddress(street: '50 W Main St', state: 'ID'),
        '50 W Main St, ID',
      );
      expect(formatStreetAddress(street: ' ', city: 'Rexburg'), isNull);
    });

    test('a typed address in another city than the pin is caught', () {
      const typed = '1200 Ocean Ave, Santa Monica, CA 90401';
      expect(addressIsInCity(typed, 'Rexburg'), isFalse);
      expect(addressIsInCity(typed, 'Santa Monica'), isTrue);
      expect(addressIsInCity(typed, 'santa monica'), isTrue);
      expect(addressIsInCity(typed, null), isTrue);
    });

    test('browse areas round-trip and drop the country', () {
      const area = BrowseArea(
        label: 'Gilbert, AZ',
        center: LatLng(33.3528, -111.7890),
      );
      final restored = BrowseArea.fromMap(area.toMap())!;
      expect(restored.label, 'Gilbert, AZ');
      expect(restored.center, area.center);
      expect(BrowseArea.fromMap({'label': 'Broken'}), isNull);
      expect(browseAreaLabel('Gilbert, AZ, USA'), 'Gilbert, AZ');
      expect(browseAreaLabel('Gilbert, AZ 85234, USA'), 'Gilbert, AZ 85234');
      expect(browseAreaLabel('83440, Rexburg, ID, USA'), 'Rexburg, ID 83440');
    });
  });

  group('Sale serialization', () {
    test('fromMap converts Firestore values into a Sale', () {
      final sale = Sale.fromMap(saleData(), id: 'sale-1');

      expect(sale.id, 'sale-1');
      expect(sale.title, 'Neighborhood sale');
      expect(sale.categories, ['Furniture', 'Tools']);
      expect(sale.pinAlignment, const Alignment(0.25, -0.5));
      expect(sale.startsAt, DateTime(2026, 10, 10, 8));
      expect(sale.endsAt, DateTime(2026, 10, 10, 14));
      expect(sale.location.latitude, closeTo(40.7608, 0.0001));
      expect(sale.photoUrls, ['https://example.com/photo.jpg']);
    });

    test('fromMap supplies safe defaults for optional legacy fields', () {
      final data = saleData()
        ..remove('type')
        ..remove('status')
        ..remove('ownerId')
        ..remove('latitude')
        ..remove('longitude')
        ..remove('photoUrls')
        ..remove('pinX')
        ..remove('pinY');

      final sale = Sale.fromMap(data);

      expect(sale.type, 'Garage sale');
      expect(sale.status, 'active');
      expect(sale.ownerId, isNull);
      expect(sale.hasLocation, isFalse);
      expect(sale.photoUrls, isEmpty);
      expect(sale.pinAlignment, Alignment.center);
      expect(sale.effectiveSchedule, hasLength(1));
    });

    test('fromMap reads daily hours for a multi-day sale', () {
      final data = saleData(endsAt: DateTime(2026, 10, 11, 13))
        ..['schedule'] = [
          {
            'startsAt': Timestamp.fromDate(DateTime(2026, 10, 10, 8)),
            'endsAt': Timestamp.fromDate(DateTime(2026, 10, 10, 16)),
          },
          {
            'startsAt': Timestamp.fromDate(DateTime(2026, 10, 11, 9)),
            'endsAt': Timestamp.fromDate(DateTime(2026, 10, 11, 13)),
          },
        ];

      final sale = Sale.fromMap(data);

      expect(sale.effectiveSchedule, hasLength(2));
      expect(sale.effectiveSchedule.last.startsAt, DateTime(2026, 10, 11, 9));
      expect(sale.effectiveSchedule.last.endsAt, DateTime(2026, 10, 11, 13));
    });

    test('fromMap safely ignores a malformed schedule entry', () {
      final data = saleData(endsAt: DateTime(2026, 10, 12, 13))
        ..['schedule'] = [
          {
            'startsAt': Timestamp.fromDate(DateTime(2026, 10, 10, 8)),
            'endsAt': Timestamp.fromDate(DateTime(2026, 10, 10, 16)),
          },
          {'startsAt': 'not a timestamp', 'endsAt': null},
          {
            'startsAt': Timestamp.fromDate(DateTime(2026, 10, 12, 9)),
            'endsAt': Timestamp.fromDate(DateTime(2026, 10, 12, 13)),
          },
        ];

      final sale = Sale.fromMap(data);

      expect(sale.effectiveSchedule, hasLength(2));
      expect(sale.effectiveSchedule.last.startsAt, DateTime(2026, 10, 12, 9));
    });

    test(
      'toFirestore preserves editable data and omits creation time on edit',
      () {
        final data = sampleSale().toFirestore(
          'owner-1',
          uploadedPhotoUrls: const ['https://example.com/new.jpg'],
          includeCreatedAt: false,
        );

        expect(data['ownerId'], 'owner-1');
        expect(data['startsAt'], isA<Timestamp>());
        expect(data['endsAt'], isA<Timestamp>());
        expect(data['photoUrls'], ['https://example.com/new.jpg']);
        expect(data['schedule'], hasLength(1));
        expect((data['schedule'] as List).first['startsAt'], isA<Timestamp>());
        expect(data.containsKey('createdAt'), isFalse);
      },
    );

    test('displayAddress keeps apartment and unit details', () {
      expect(sampleSale(unit: '4B').displayAddress, '123 Main Street, Unit 4B');
      expect(
        sampleSale(unit: 'Apt 4B').displayAddress,
        '123 Main Street, Apt 4B',
      );
    });
  });

  group('Sale visibility and expiration', () {
    final now = DateTime(2026, 10, 10, 12);

    test('active located sale remains visible before its end time', () {
      expect(sampleSale().isVisibleAt(now), isTrue);
    });

    test('expired, ended, and unlocated sales are hidden', () {
      expect(
        sampleSale(endsAt: DateTime(2026, 10, 10, 11)).isVisibleAt(now),
        isFalse,
      );
      expect(sampleSale(status: 'ended').isVisibleAt(now), isFalse);
      expect(
        sampleSale(latitude: null, longitude: null).isVisibleAt(now),
        isFalse,
      );
    });
  });

  group('Schedule display', () {
    test('collapses matching multi-day hours into one weekday range', () {
      final schedule = [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 13, 9),
          endsAt: DateTime(2026, 10, 13, 17),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 14, 9),
          endsAt: DateTime(2026, 10, 14, 17),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 15, 9),
          endsAt: DateTime(2026, 10, 15, 17),
        ),
      ];

      expect(formatSaleScheduleRows(schedule), [
        (day: 'Tue–Thu, Oct 13–15', hours: '9 AM–5 PM'),
      ]);
      expect(
        formatSaleScheduleSummary(schedule),
        'Tuesday–Thursday · 9:00 AM–5:00 PM',
      );
    });

    group('day hours', () {
      final tuesday = DateTime(2026, 10, 13);
      final wednesday = DateTime(2026, 10, 14);
      final thursday = DateTime(2026, 10, 15);
      const originalHours = (
        opens: TimeOfDay(hour: 9, minute: 0),
        closes: TimeOfDay(hour: 17, minute: 0),
      );
      const newHours = (
        opens: TimeOfDay(hour: 10, minute: 0),
        closes: TimeOfDay(hour: 16, minute: 0),
      );
      const customHours = (
        opens: TimeOfDay(hour: 12, minute: 0),
        closes: TimeOfDay(hour: 15, minute: 0),
      );

      test('changing the first day sets every day to its hours', () {
        final updated = updateSaleDayHours(
          {
            tuesday: originalHours,
            wednesday: originalHours,
            thursday: originalHours,
          },
          tuesday,
          newHours,
          firstDay: tuesday,
          laterDaysCustomized: false,
        );

        expect(updated.values, everyElement(newHours));
      });

      test('changing a later day leaves the other days unchanged', () {
        final updated = updateSaleDayHours(
          {tuesday: originalHours, wednesday: originalHours},
          wednesday,
          newHours,
          firstDay: tuesday,
          laterDaysCustomized: false,
        );

        expect(updated[tuesday], originalHours);
        expect(updated[wednesday], newHours);
      });

      test('after a later day changes, the first day changes alone', () {
        final updated = updateSaleDayHours(
          {
            tuesday: originalHours,
            wednesday: customHours,
            thursday: originalHours,
          },
          tuesday,
          newHours,
          firstDay: tuesday,
          laterDaysCustomized: true,
        );

        expect(updated[tuesday], newHours);
        expect(updated[wednesday], customHours);
        expect(updated[thursday], originalHours);
      });
    });

    test('keeps separate lines when a day has different hours', () {
      final schedule = [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 13, 9),
          endsAt: DateTime(2026, 10, 13, 17),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 14, 10),
          endsAt: DateTime(2026, 10, 14, 15),
        ),
      ];

      expect(formatSaleScheduleRows(schedule), hasLength(2));
    });

    test('groups adjacent matching days and leaves other hours separate', () {
      final schedule = [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 13, 9),
          endsAt: DateTime(2026, 10, 13, 17),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 14, 9),
          endsAt: DateTime(2026, 10, 14, 17),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 15, 10),
          endsAt: DateTime(2026, 10, 15, 14),
        ),
      ];

      expect(formatSaleScheduleRows(schedule), [
        (day: 'Tue–Wed, Oct 13–14', hours: '9 AM–5 PM'),
        (day: 'Thu, Oct 15', hours: '10 AM–2 PM'),
      ]);
    });
  });

  group('Posting validation', () {
    final now = DateTime(2026, 10, 10, 12);

    String? validate({
      required int step,
      int photoCount = 1,
      String title = 'Neighborhood sale',
      String description = 'Furniture, tools, and household items.',
      int categoryCount = 2,
      String address = '123 Main Street',
      bool hasLocation = true,
      DateTime? startsAt,
      DateTime? endsAt,
    }) {
      return postingValidationMessage(
        step: step,
        photoCount: photoCount,
        title: title,
        description: description,
        categoryCount: categoryCount,
        address: address,
        hasLocation: hasLocation,
        startsAt: startsAt ?? DateTime(2026, 10, 11, 8),
        endsAt: endsAt ?? DateTime(2026, 10, 11, 14),
        now: now,
      );
    }

    test('requires a featured photo', () {
      expect(
        validate(step: 0, photoCount: 0),
        'Add at least one photo before continuing.',
      );
    });

    test('validates title, description, and category limits', () {
      expect(validate(step: 1, title: 'x'), 'Enter a sale title.');
      expect(
        validate(step: 1, title: List.filled(101, 'x').join()),
        'Keep the sale title under 100 characters.',
      );
      expect(
        validate(step: 1, description: 'short'),
        'Add a short description with at least 10 characters.',
      );
      expect(
        validate(step: 1, description: List.filled(2001, 'x').join()),
        'Keep the description under 2000 characters.',
      );
      expect(
        validate(step: 1, categoryCount: 0),
        'Choose at least one tag.',
      );
    });

    test('requires a bounded address and map location', () {
      expect(validate(step: 2, address: '123'), 'Enter the sale address.');
      expect(
        validate(step: 2, address: List.filled(201, 'x').join()),
        'Keep the address under 200 characters.',
      );
      expect(
        validate(step: 2, hasLocation: false),
        'Set the exact map location.',
      );
    });

    test('requires complete, ordered, future schedule values', () {
      expect(
        postingValidationMessage(
          step: 3,
          photoCount: 1,
          title: 'Neighborhood sale',
          description: 'Furniture, tools, and household items.',
          categoryCount: 2,
          address: '123 Main Street',
          hasLocation: true,
          startsAt: null,
          endsAt: null,
          now: now,
        ),
        'Choose the start and end date and time.',
      );
      expect(
        validate(
          step: 3,
          startsAt: DateTime(2026, 10, 11, 14),
          endsAt: DateTime(2026, 10, 11, 8),
        ),
        'End time must be after the start time.',
      );
      expect(
        validate(
          step: 3,
          startsAt: DateTime(2026, 10, 9, 8),
          endsAt: DateTime(2026, 10, 9, 14),
        ),
        'The sale must end in the future.',
      );
      expect(validate(step: 3), isNull);
    });

    test('validates the opening and closing time for every day', () {
      final schedule = [
        SaleDayHours(
          startsAt: DateTime(2026, 10, 11, 8),
          endsAt: DateTime(2026, 10, 11, 14),
        ),
        SaleDayHours(
          startsAt: DateTime(2026, 10, 12, 15),
          endsAt: DateTime(2026, 10, 12, 9),
        ),
      ];

      expect(
        postingValidationMessage(
          step: 3,
          photoCount: 1,
          title: 'Neighborhood sale',
          description: 'Furniture, tools, and household items.',
          categoryCount: 2,
          address: '123 Main Street',
          hasLocation: true,
          startsAt: schedule.first.startsAt,
          endsAt: schedule.last.endsAt,
          now: now,
          schedule: schedule,
        ),
        'Closing time must be after opening time on Mon, Oct 12.',
      );
    });

    test('allows a sale to run longer than seven days', () {
      final schedule = List.generate(8, (index) {
        final date = DateTime(2026, 10, 11 + index);
        return SaleDayHours(
          startsAt: DateTime(date.year, date.month, date.day, 8),
          endsAt: DateTime(date.year, date.month, date.day, 14),
        );
      });

      expect(
        postingValidationMessage(
          step: 3,
          photoCount: 1,
          title: 'Neighborhood sale',
          description: 'Furniture, tools, and household items.',
          categoryCount: 2,
          address: '123 Main Street',
          hasLocation: true,
          startsAt: schedule.first.startsAt,
          endsAt: schedule.last.endsAt,
          now: now,
          schedule: schedule,
        ),
        isNull,
      );
    });
  });
}
