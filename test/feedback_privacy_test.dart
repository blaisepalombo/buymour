import 'package:buymour2/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('appearance setting offers system, light, and dark modes', (
    tester,
  ) async {
    final store = _ThemePreferenceStore();
    await DisplayPreferences.instance.initialize(store);
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: DisplayPreferences.instance,
        builder: (context, _) => MaterialApp(
          theme: buymourTheme(Brightness.light),
          darkTheme: buymourTheme(Brightness.dark),
          themeMode: DisplayPreferences.instance.themeMode,
          home: const FeedbackPrivacyScreen(),
        ),
      ),
    );

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    expect(find.text('Use device setting'), findsWidgets);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    expect(store.savedThemeMode, ThemeMode.dark);
    expect(
      Theme.of(tester.element(find.text('Settings & privacy'))).brightness,
      Brightness.dark,
    );

    await DisplayPreferences.instance.setThemeMode(ThemeMode.system);
  });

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
      find.textContaining('when you open the Map or choose a distance filter'),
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

    await tester.scrollUntilVisible(find.text('Send beta feedback'), 200);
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

class _ThemePreferenceStore extends SaleDraftStore {
  ThemeMode savedThemeMode = ThemeMode.system;

  @override
  Future<void> clear() async {}

  @override
  Future<SaleDraft?> load() async => null;

  @override
  Future<void> save(SaleDraft draft) async {}

  @override
  Future<ThemeMode> loadThemeMode() async => savedThemeMode;

  @override
  Future<void> saveThemeMode(ThemeMode themeMode) async {
    savedThemeMode = themeMode;
  }
}
