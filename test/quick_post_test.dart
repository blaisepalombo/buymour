import 'package:buymour2/quick_post.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets("Quick post sends the host's words and opens the draft", (
    tester,
  ) async {
    Map<String, Object?>? sent;
    Object? popped;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                popped = await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => QuickPostScreen(
                      draftSale: (request) async {
                        sent = request;
                        return {
                          'isSale': true,
                          'title': 'Moving sale',
                          'description': 'Couch and tools.',
                          'saleType': 'Moving sale',
                          'tags': ['Furniture', 'Tools'],
                          'address': '123 Main St, McKinney, TX',
                          'days': [
                            {
                              'date': '2026-11-21',
                              'start': '08:00',
                              'end': '14:00',
                            },
                          ],
                          'missing': [],
                        };
                      },
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Too short: asks for more, without calling Claude.
    await tester.enterText(find.byKey(const Key('quick-post-text')), 'Sale');
    await tester.tap(find.byKey(const Key('quick-post-fill-in')));
    await tester.pump();
    expect(find.textContaining('a few words'), findsOneWidget);
    expect(sent, isNull);

    await tester.enterText(
      find.byKey(const Key('quick-post-text')),
      'Moving sale Saturday 8-2 at 123 Main St. Couch, tools.',
    );
    await tester.tap(find.byKey(const Key('quick-post-fill-in')));
    await tester.pumpAndSettle();
    expect(sent?['text'], contains('Moving sale Saturday'));
    expect(sent?['images'], isEmpty);
    expect(find.text('Your draft is ready'), findsOneWidget);

    await tester.tap(find.byKey(const Key('quick-post-review')));
    await tester.pumpAndSettle();
    expect(popped, isA<Object>());
    expect((popped as dynamic).title, 'Moving sale');
  });

  testWidgets("Quick post says so when the text isn't a sale", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: QuickPostScreen(draftSale: (_) async => {'isSale': false}),
      ),
    );
    await tester.enterText(
      find.byKey(const Key('quick-post-text')),
      'Just saying hello to everyone here.',
    );
    await tester.tap(find.byKey(const Key('quick-post-fill-in')));
    await tester.pumpAndSettle();
    expect(find.textContaining('doesn’t read like a sale'), findsOneWidget);
  });

  group('QuickPostResult', () {
    test('turns Claude\'s reply into a draft', () {
      final result = QuickPostResult.fromJson({
        'isSale': true,
        'title': 'Big family garage sale',
        'description': 'Tools and baby clothes.',
        'saleType': 'Garage sale',
        'tags': ['Tools', 'Baby/kids'],
        'address': '123 Main St, McKinney, TX',
        'days': [
          {'date': '2026-11-15', 'start': '08:00', 'end': '12:00'},
          {'date': '2026-11-14', 'start': '07:30', 'end': '14:00'},
          {'date': 'bad', 'start': '08:00', 'end': '12:00'},
        ],
        'missing': ['No end time on Sunday'],
      });
      expect(result.isSale, isTrue);
      expect(result.days, hasLength(2));

      final draft = result.toDraft(const []);
      expect(draft.title, 'Big family garage sale');
      expect(draft.selectedCategories, ['Tools', 'Baby/kids']);
      expect(draft.startDate, DateTime(2026, 11, 14));
      expect(draft.endDate, DateTime(2026, 11, 15));
      expect(draft.schedule.first.startsAt, DateTime(2026, 11, 14, 7, 30));
      expect(draft.hasCustomizedDailyHours, isTrue);
      expect(draft.currentStep, 0);
    });

    test('a post with no days leaves the dates empty', () {
      final draft = QuickPostResult.fromJson({
        'isSale': true,
        'title': 'Sale',
      }).toDraft(const []);
      expect(draft.startDate, isNull);
      expect(draft.schedule, isEmpty);
      expect(draft.hasCustomizedDailyHours, isFalse);
    });
  });
}
