import 'package:buymour2/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('import parser extracts common sale details', () {
    final result = parseImportedSaleText(
      '''
Huge Moving Sale
255 E Main Street, Rexburg, ID 83440
October 18-19, 2026 from 9:00 AM - 5:00 PM
Furniture, tools, clothes, and kitchen items.
''',
      sourceUrl: 'https://example.com/original',
      now: DateTime(2026, 10, 15),
    );

    expect(result.title, 'Huge Moving Sale');
    expect(result.saleType, 'Moving sale');
    expect(result.address, contains('255 E Main Street'));
    expect(result.categories, containsAll(['Tools', 'Furniture', 'Clothing']));
    expect(result.startDate, DateTime(2026, 10, 18));
    expect(result.endDate, DateTime(2026, 10, 19));
    expect(result.schedule, hasLength(2));
    expect(result.schedule.first.startsAt.hour, 9);
    expect(result.schedule.first.endsAt.hour, 17);
    expect(
      result.description,
      contains('Original post: https://example.com/original'),
    );
  });

  test('import parser leaves uncertain fields for review', () {
    final result = parseImportedSaleText(
      'Lots of great stuff this weekend. Message me for the address.',
      now: DateTime(2026, 10, 15),
    );

    expect(
      result.title,
      'Lots of great stuff this weekend. Message me for the address.',
    );
    expect(result.saleType, 'Other');
    expect(result.address, isEmpty);
    expect(result.startDate, isNull);
    expect(result.schedule, isEmpty);
  });

  test('import parser understands ordinal dates and day-specific hours', () {
    final result = parseImportedSaleText('''
Huge Estate Sale
October 16th–18th, 2026
Friday–Saturday: 9 AM–3 PM
Sunday: 10 AM–2 PM
Furniture, tools, and collectibles.
''', now: DateTime(2026, 10, 15));

    expect(result.startDate, DateTime(2026, 10, 16));
    expect(result.endDate, DateTime(2026, 10, 18));
    expect(result.schedule, hasLength(3));
    expect(result.schedule[0].startsAt.hour, 9);
    expect(result.schedule[0].endsAt.hour, 15);
    expect(result.schedule[1].startsAt.hour, 9);
    expect(result.schedule[1].endsAt.hour, 15);
    expect(result.schedule[2].startsAt.hour, 10);
    expect(result.schedule[2].endsAt.hour, 14);
  });

  test('import parser understands Facebook-style event endpoints', () {
    final result = parseImportedSaleText('''
Community Yard Sale
Thu, Oct 22 at 8:00 AM – Sat, Oct 24 at 2:00 PM
123 Main Street, Rexburg, ID 83440
''', now: DateTime(2026, 10, 15));

    expect(result.startDate, DateTime(2026, 10, 22));
    expect(result.endDate, DateTime(2026, 10, 24));
    expect(result.schedule, hasLength(3));
    expect(result.schedule.first.startsAt.hour, 8);
    expect(result.schedule.first.endsAt.hour, 14);
  });

  test('import parser understands numeric date ranges and shorthand hours', () {
    final result = parseImportedSaleText('''
Garage sale
10/24/26 - 10/25/26
8-12 PM
''', now: DateTime(2026, 10, 15));

    expect(result.startDate, DateTime(2026, 10, 24));
    expect(result.endDate, DateTime(2026, 10, 25));
    expect(result.schedule, hasLength(2));
    expect(result.schedule.first.startsAt.hour, 8);
    expect(result.schedule.first.endsAt.hour, 12);
  });

  test('import parser recognizes eastern Idaho grid addresses', () {
    final result = parseImportedSaleText('''
Huge Vintage Estate Sale
🏡 4689 E 102 N, Rigby, ID 83442 📍 Head toward Ririe!
October 16-18, 2026 from 9 AM-3 PM
''', now: DateTime(2026, 10, 15));

    expect(result.address, '4689 E 102 N, Rigby, ID 83442');
  });

  test('import parser recognizes labeled grid addresses', () {
    final result = parseImportedSaleText('''
Garage sale
Location: 3477 W 3800 S, Rexburg, ID 83440
10/24/26 from 8 AM-1 PM
''', now: DateTime(2026, 10, 15));

    expect(result.address, '3477 W 3800 S, Rexburg, ID 83440');
  });
}
