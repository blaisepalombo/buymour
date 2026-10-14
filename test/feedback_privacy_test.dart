import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('feedback and privacy screen explains beta data use', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: FeedbackPrivacyScreen()));

    expect(find.text('Settings & privacy'), findsOneWidget);
    expect(find.text('Directions app'), findsOneWidget);
    expect(find.text('Help shape BuyMour'), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Public sale information'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Public sale information'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Nearby sales'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Nearby sales'), findsOneWidget);
    expect(
      find.textContaining('only if you choose a distance filter'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('Beta measurement'),
      300,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('Beta measurement'), findsOneWidget);
    expect(
      find.textContaining('app opens, sale-detail opens, directions taps'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('Feedback email'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Feedback email'), findsOneWidget);
  });

  testWidgets('feedback button prepares an email to the beta inbox', (
    tester,
  ) async {
    Uri? openedUri;
    await tester.pumpWidget(
      MaterialApp(
        home: FeedbackPrivacyScreen(
          onSendFeedback: (uri) async {
            openedUri = uri;
            return true;
          },
        ),
      ),
    );

    await tester.tap(find.text('Send beta feedback'));
    await tester.pump();

    expect(openedUri?.scheme, 'mailto');
    expect(openedUri?.path, 'beta@buymour.com');
    expect(openedUri?.queryParameters['subject'], 'BuyMour beta feedback');
  });

  testWidgets('info button opens the feedback and privacy screen', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(appBar: AppBar(actions: const [BetaInfoButton()])),
      ),
    );

    await tester.tap(find.byTooltip('Settings and privacy'));
    await tester.pumpAndSettle();

    expect(find.text('Settings & privacy'), findsOneWidget);
  });
}
