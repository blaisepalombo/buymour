import 'dart:convert';

import 'package:buymour2/accounts.dart';
import 'package:buymour2/post_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('canImportPostLinks', () {
    test('needs the verified BuyMour account', () {
      const admin = AccountUser(
        uid: 'a',
        isAnonymous: false,
        email: 'buymour@gmail.com',
        providers: {AccountProvider.google},
      );
      const someoneElse = AccountUser(
        uid: 'b',
        isAnonymous: false,
        email: 'someone@gmail.com',
        providers: {AccountProvider.google},
      );
      const unverified = AccountUser(
        uid: 'c',
        isAnonymous: false,
        email: 'buymour@gmail.com',
        providers: {AccountProvider.email},
      );
      // Tests run off the web, so only the account decides.
      expect(canImportPostLinks(admin), isTrue);
      expect(canImportPostLinks(someoneElse), isFalse);
      expect(canImportPostLinks(unverified), isFalse);
      expect(canImportPostLinks(null), isFalse);
    });
  });

  group('ReadPost.fromScriptResult', () {
    final payload = jsonEncode({
      'text': ' Garage sale Saturday ',
      'images': ['https://scontent.example/1.jpg', 3],
      'url': 'https://m.facebook.com/groups/1/posts/2',
    });

    test('reads iOS (encoded once) and Android (encoded twice) results', () {
      for (final result in [payload, jsonEncode(payload)]) {
        final read = ReadPost.fromScriptResult(result)!;
        expect(read.text, 'Garage sale Saturday');
        expect(read.imageUrls, ['https://scontent.example/1.jpg']);
        expect(read.url, contains('facebook.com'));
      }
    });

    test('returns null for anything else', () {
      expect(ReadPost.fromScriptResult(null), isNull);
      expect(ReadPost.fromScriptResult('not json'), isNull);
    });
  });

  group('PostImportResult', () {
    test('turns Claude\'s reply into a draft', () {
      final result = PostImportResult.fromJson({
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
      final draft = PostImportResult.fromJson({
        'isSale': true,
        'title': 'Sale',
      }).toDraft(const []);
      expect(draft.startDate, isNull);
      expect(draft.schedule, isEmpty);
      expect(draft.hasCustomizedDailyHours, isFalse);
    });
  });
}
