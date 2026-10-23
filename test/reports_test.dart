import 'package:buymour2/accounts.dart';
import 'package:buymour2/main.dart';
import 'package:buymour2/reports.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'accounts_test.dart' show FakeAccountBackend;

Sale reportableSale({String? ownerId, bool hidden = false}) {
  final startsAt = DateTime.now().add(const Duration(days: 1));
  return Sale(
    id: 'sale-1',
    title: 'Maple Street sale',
    address: '50 W Main St',
    time: 'Saturday',
    description: 'Tools, toys, and a couch.',
    categories: const ['Tools'],
    color: buymourGreen,
    pinAlignment: Alignment.center,
    latitude: 43.82,
    longitude: -111.79,
    startsAt: startsAt,
    endsAt: startsAt.add(const Duration(hours: 6)),
    ownerId: ownerId,
    hidden: hidden,
  );
}

Widget detailApp(Sale sale, {SaleReportSubmitter? onReport}) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => ListView(
          children: saleDetailsSections(context, sale, onReport: onReport),
        ),
      ),
    ),
  );
}

Future<void> openReportSheet(WidgetTester tester) async {
  final link = find.byKey(const Key('report-sale'));
  await tester.ensureVisible(link);
  await tester.tap(link);
  await tester.pumpAndSettle();
}

void main() {
  final originalAccount = AccountController.instance;
  tearDown(() => AccountController.instance = originalAccount);

  test('reports carry the reason and a trimmed note', () {
    final data = saleReportData(
      saleId: 'sale-1',
      reporterId: 'shopper-1',
      reason: ReportReason.misleading,
      note: '  Wrong address.  ',
    );
    expect(saleReportId('sale-1', 'shopper-1'), 'sale-1_shopper-1');
    expect(data['reason'], 'misleading');
    expect(data['note'], 'Wrong address.');
    expect(data['createdAt'], isA<FieldValue>());

    final noNote = saleReportData(
      saleId: 'sale-1',
      reporterId: 'shopper-1',
      reason: ReportReason.spam,
      note: '   ',
    );
    expect(noNote.containsKey('note'), isFalse);
  });

  testWidgets('a shopper reports a sale with a reason and note', (
    tester,
  ) async {
    ReportReason? sentReason;
    String? sentNote;
    await tester.pumpWidget(
      detailApp(
        reportableSale(ownerId: 'organizer'),
        onReport: (reason, note) async {
          sentReason = reason;
          sentNote = note;
          return true;
        },
      ),
    );

    await openReportSheet(tester);
    expect(find.text('Report this sale'), findsWidgets);

    await tester.tap(find.byKey(const Key('report-submit')));
    await tester.pump();
    expect(find.text('Choose a reason.'), findsOneWidget);
    expect(sentReason, isNull);

    await tester.tap(find.byKey(const Key('report-spam')));
    await tester.enterText(
      find.byKey(const Key('report-note')),
      'Wants a deposit first',
    );
    await tester.ensureVisible(find.byKey(const Key('report-submit')));
    await tester.tap(find.byKey(const Key('report-submit')));
    await tester.pumpAndSettle();

    expect(sentReason, ReportReason.spam);
    expect(sentNote, 'Wants a deposit first');
    expect(find.text('Thanks. BuyMour will review this sale.'), findsOneWidget);
  });

  testWidgets('a repeat report is acknowledged without an error', (
    tester,
  ) async {
    await tester.pumpWidget(
      detailApp(
        reportableSale(ownerId: 'organizer'),
        onReport: (_, _) async => false,
      ),
    );
    await openReportSheet(tester);
    await tester.tap(find.byKey(const Key('report-over')));
    await tester.ensureVisible(find.byKey(const Key('report-submit')));
    await tester.tap(find.byKey(const Key('report-submit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('already reported'), findsOneWidget);
  });

  testWidgets('organizers do not see a report link on their own sale', (
    tester,
  ) async {
    final account = AccountController(
      FakeAccountBackend(
        user: const AccountUser(
          uid: 'organizer',
          isAnonymous: false,
          providers: {AccountProvider.google},
        ),
        displayName: 'Pat',
      ),
    );
    await account.start();
    AccountController.instance = account;

    await tester.pumpWidget(detailApp(reportableSale(ownerId: 'organizer')));
    expect(find.byKey(const Key('report-sale')), findsNothing);

    await tester.pumpWidget(detailApp(reportableSale(ownerId: 'someone-else')));
    expect(find.byKey(const Key('report-sale')), findsOneWidget);
  });

  test('hidden sales disappear for shoppers', () {
    final now = DateTime.now();
    expect(reportableSale().isVisibleAt(now), isTrue);
    expect(reportableSale(hidden: true).isVisibleAt(now), isFalse);

    final fromFirestore = Sale.fromMap({
      'title': 'Hidden sale',
      'address': '50 W Main St',
      'timeLabel': 'Saturday',
      'description': 'Tools and toys.',
      'categories': ['Tools'],
      'startsAt': Timestamp.fromDate(now.add(const Duration(days: 1))),
      'endsAt': Timestamp.fromDate(now.add(const Duration(days: 2))),
      'latitude': 43.82,
      'longitude': -111.79,
      'hidden': true,
    });
    expect(fromFirestore.hidden, isTrue);
    expect(fromFirestore.isVisibleAt(now), isFalse);
  });

  testWidgets('community rules open from the report sheet', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      detailApp(
        reportableSale(ownerId: 'organizer'),
        onReport: (_, _) async => true,
      ),
    );
    await openReportSheet(tester);
    final rulesLink = find.text('Read the community rules');
    await tester.ensureVisible(rulesLink);
    await tester.tap(rulesLink);
    await tester.pumpAndSettle();

    expect(find.text('Community rules'), findsOneWidget);
    expect(find.text('Nothing illegal or dangerous'), findsOneWidget);
  });

  testWidgets('settings link to the rules, terms, and privacy policy', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: FeedbackPrivacyScreen()));
    await tester.scrollUntilVisible(find.text('Privacy policy'), 300);

    expect(find.text('Terms of use'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    await tester.tap(find.text('Community rules'));
    await tester.pumpAndSettle();
    expect(find.text('Be honest'), findsOneWidget);
  });

  group('accessibility', () {
    Future<void> pumpThemed(
      WidgetTester tester,
      Widget child,
      Brightness brightness, {
      double textScale = 1,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buymourTheme(brightness),
          home: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> expectAccessible(WidgetTester tester) async {
      final handle = tester.ensureSemantics();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    }

    for (final brightness in Brightness.values) {
      testWidgets('the report sheet meets guidelines in ${brightness.name}', (
        tester,
      ) async {
        await pumpThemed(
          tester,
          Scaffold(body: ReportSaleSheet(onSubmit: (_, _) async => true)),
          brightness,
        );
        await expectAccessible(tester);
      });

      testWidgets('community rules meet guidelines in ${brightness.name}', (
        tester,
      ) async {
        await pumpThemed(tester, const CommunityRulesScreen(), brightness);
        await expectAccessible(tester);
      });
    }

    testWidgets('both screens handle 200% text without overflowing', (
      tester,
    ) async {
      await pumpThemed(
        tester,
        Scaffold(body: ReportSaleSheet(onSubmit: (_, _) async => true)),
        Brightness.light,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      await pumpThemed(
        tester,
        const CommunityRulesScreen(),
        Brightness.light,
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('screen readers hear the sheet title as a heading', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpThemed(
        tester,
        Scaffold(body: ReportSaleSheet(onSubmit: (_, _) async => true)),
        Brightness.light,
      );
      expect(
        tester.getSemantics(find.text('Report this sale')),
        matchesSemantics(label: 'Report this sale', isHeader: true),
      );
      handle.dispose();
    });
  });
}
