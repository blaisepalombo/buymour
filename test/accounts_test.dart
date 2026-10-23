import 'dart:async';

import 'package:buymour2/accounts.dart';
import 'package:buymour2/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAccountBackend implements AccountBackend {
  FakeAccountBackend({AccountUser? user, this.displayName})
    : _user = user ?? const AccountUser(uid: 'visitor', isAnonymous: true);

  AccountUser? _user;
  String? displayName;
  final changes = StreamController<AccountUser?>.broadcast();
  Object? nextError;
  String? reauthPassword;
  bool reauthenticated = false;
  bool deleted = false;
  bool verificationSent = false;
  bool verifyOnReload = false;

  /// When set, signing out waits for it, like a slow network.
  Completer<void>? signOutGate;

  /// What signing in with Google or Apple produces.
  AccountUser providerUser = const AccountUser(
    uid: 'visitor',
    isAnonymous: false,
    email: 'pat@example.com',
    emailVerified: true,
    providers: {AccountProvider.google},
    providerDisplayName: 'Pat Seller',
  );

  void _throwIfQueued() {
    final error = nextError;
    nextError = null;
    if (error != null) throw error;
  }

  @override
  AccountUser? get currentUser => _user;

  @override
  Stream<AccountUser?> userChanges() => changes.stream;

  @override
  Future<void> signInWithProvider(AccountProvider provider) async {
    _throwIfQueued();
    _user = providerUser;
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    _throwIfQueued();
    _user = AccountUser(
      uid: 'visitor',
      isAnonymous: false,
      email: email,
      emailVerified: true,
      providers: const {AccountProvider.email},
    );
  }

  @override
  Future<void> createEmailAccount(String email, String password) async {
    _throwIfQueued();
    _user = AccountUser(
      uid: 'visitor',
      isAnonymous: false,
      email: email,
      providers: const {AccountProvider.email},
    );
    verificationSent = true;
  }

  @override
  Future<void> sendPasswordReset(String email) async => _throwIfQueued();

  @override
  Future<void> sendEmailVerification() async => verificationSent = true;

  @override
  Future<void> reloadUser() async {
    final user = _user!;
    if (!verifyOnReload) return;
    _user = AccountUser(
      uid: user.uid,
      isAnonymous: false,
      email: user.email,
      emailVerified: true,
      providers: user.providers,
    );
  }

  @override
  Future<void> reauthenticate({String? password}) async {
    _throwIfQueued();
    reauthenticated = true;
    reauthPassword = password;
  }

  @override
  Future<void> signOut() async {
    await signOutGate?.future;
    _user = const AccountUser(uid: 'visitor-2', isAnonymous: true);
  }

  @override
  Future<String?> loadDisplayName() async =>
      _user?.isAnonymous ?? true ? null : displayName;

  @override
  Future<void> saveDisplayName(String name) async {
    _throwIfQueued();
    displayName = name;
  }

  @override
  Future<void> deleteAccountAndData() async {
    deleted = true;
    _user = const AccountUser(uid: 'visitor-3', isAnonymous: true);
  }
}

Future<AccountController> startController(FakeAccountBackend backend) async {
  final controller = AccountController(backend);
  await controller.start();
  return controller;
}

/// A button that runs [ensurePostingAccount] and shows the result.
class _PostButtonHarness extends StatefulWidget {
  const _PostButtonHarness({required this.controller});

  final AccountController controller;

  @override
  State<_PostButtonHarness> createState() => _PostButtonHarnessState();
}

class _PostButtonHarnessState extends State<_PostButtonHarness> {
  String result = 'not started';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          FilledButton(
            onPressed: () async {
              final ready = await ensurePostingAccount(
                context,
                controller: widget.controller,
              );
              setState(() => result = ready ? 'ready' : 'not ready');
            },
            child: const Text('Post a sale'),
          ),
          Text('result: $result'),
        ],
      ),
    );
  }
}

Future<void> tapSubmit(WidgetTester tester) async {
  final submit = find.byKey(const Key('account-email-submit'));
  await tester.ensureVisible(submit);
  await tester.pumpAndSettle();
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

Future<void> pumpHarness(WidgetTester tester, AccountController controller) {
  return tester.pumpWidget(
    MaterialApp(home: _PostButtonHarness(controller: controller)),
  );
}

void main() {
  group('posting limits', () {
    final now = DateTime.utc(2026, 10, 21, 18);

    test('the first post starts a new 24-hour window', () {
      final stamp = postingStampFor(const {}, 'sale-1', now);
      expect(stamp['lastSaleId'], 'sale-1');
      expect(stamp['postsInWindow'], 1);
      expect(stamp['windowStart'], isA<FieldValue>());
      expect(stamp['lastPostAt'], isA<FieldValue>());
    });

    test('posts inside the window count up without restarting it', () {
      final stamp = postingStampFor(
        {
          'lastPostAt': Timestamp.fromDate(
            now.subtract(const Duration(minutes: 5)),
          ),
          'windowStart': Timestamp.fromDate(
            now.subtract(const Duration(hours: 3)),
          ),
          'postsInWindow': 4,
        },
        'sale-5',
        now,
      );
      expect(stamp['postsInWindow'], 5);
      expect(stamp.containsKey('windowStart'), isFalse);
    });

    test('a second post within a minute is refused with a clear message', () {
      expect(
        () => postingStampFor(
          {
            'lastPostAt': Timestamp.fromDate(
              now.subtract(const Duration(seconds: 20)),
            ),
            'windowStart': Timestamp.fromDate(now),
            'postsInWindow': 1,
          },
          'sale-2',
          now,
        ),
        throwsA(
          isA<AccountException>().having(
            (error) => error.message,
            'message',
            contains('Wait a minute'),
          ),
        ),
      );
    });

    test('the eleventh post in a day is refused', () {
      expect(
        () => postingStampFor(
          {
            'lastPostAt': Timestamp.fromDate(
              now.subtract(const Duration(minutes: 30)),
            ),
            'windowStart': Timestamp.fromDate(
              now.subtract(const Duration(hours: 8)),
            ),
            'postsInWindow': maxSalesPerWindow,
          },
          'sale-11',
          now,
        ),
        throwsA(isA<AccountException>()),
      );
    });

    test('the window restarts once a day has passed', () {
      final stamp = postingStampFor(
        {
          'lastPostAt': Timestamp.fromDate(
            now.subtract(const Duration(hours: 25)),
          ),
          'windowStart': Timestamp.fromDate(
            now.subtract(const Duration(hours: 25)),
          ),
          'postsInWindow': maxSalesPerWindow,
        },
        'next-day',
        now,
      );
      expect(stamp['postsInWindow'], 1);
      expect(stamp['windowStart'], isA<FieldValue>());
    });
  });

  test('form checks match the security rules', () {
    expect(displayNameError('P'), isNotNull);
    expect(displayNameError('  Pat  '), isNull);
    expect(displayNameError('x' * 41), isNotNull);
    expect(emailError('pat@example'), isNotNull);
    expect(emailError(' pat@example.com '), isNull);
    expect(passwordError('short'), isNotNull);
    expect(passwordError('long enough'), isNull);
  });

  test('posting needs a verified account with a public name', () async {
    final visitor = await startController(FakeAccountBackend());
    expect(visitor.canPost, isFalse);

    final unverified = await startController(
      FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          email: 'pat@example.com',
          providers: {AccountProvider.email},
        ),
        displayName: 'Pat',
      ),
    );
    expect(unverified.canPost, isFalse);

    final unnamed = await startController(
      FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          providers: {AccountProvider.apple},
        ),
      ),
    );
    expect(unnamed.canPost, isFalse);

    final ready = await startController(
      FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          providers: {AccountProvider.apple},
        ),
        displayName: 'Pat',
      ),
    );
    expect(ready.canPost, isTrue);
  });

  testWidgets('a visitor signs in with Google and picks a public name', (
    tester,
  ) async {
    final backend = FakeAccountBackend();
    final controller = await startController(backend);
    await pumpHarness(tester, controller);

    await tester.tap(find.text('Post a sale'));
    await tester.pumpAndSettle();
    expect(find.text('Create an account to post'), findsOneWidget);
    expect(find.text('Continue with Apple'), findsOneWidget);
    expect(find.text('Continue with email'), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-google')));
    await tester.pumpAndSettle();
    expect(find.text('What should shoppers see?'), findsOneWidget);
    // Prefilled with the name Google shared.
    expect(find.text('Pat Seller'), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-display-name-save')));
    await tester.pumpAndSettle();

    expect(backend.displayName, 'Pat Seller');
    expect(find.text('result: ready'), findsOneWidget);
  });

  testWidgets('closing the sign-in sheet shows no error', (tester) async {
    final backend = FakeAccountBackend()..nextError = const AccountCanceled();
    final controller = await startController(backend);
    await pumpHarness(tester, controller);

    await tester.tap(find.text('Post a sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-apple')));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.error_outline), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('result: not ready'), findsOneWidget);
  });

  testWidgets('a new email account must verify before choosing a name', (
    tester,
  ) async {
    final backend = FakeAccountBackend();
    final controller = await startController(backend);
    await pumpHarness(tester, controller);

    await tester.tap(find.text('Post a sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-email')));
    await tester.pumpAndSettle();

    await tapSubmit(tester);
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Use at least 8 characters.'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('account-email-field')),
      'pat@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('account-password-field')),
      'correct horse',
    );
    await tapSubmit(tester);

    expect(backend.verificationSent, isTrue);
    expect(find.text('Check your inbox'), findsOneWidget);
    expect(find.textContaining('pat@example.com'), findsOneWidget);

    await tester.tap(find.byKey(const Key('account-verified')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not verified yet'), findsOneWidget);

    backend.verifyOnReload = true;
    await tester.tap(find.byKey(const Key('account-verified')));
    await tester.pumpAndSettle();
    expect(find.text('What should shoppers see?'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('account-display-name')),
      'Maple St. Neighbors',
    );
    await tester.tap(find.byKey(const Key('account-display-name-save')));
    await tester.pumpAndSettle();

    // Straight back to posting, with no extra confirmation.
    expect(find.byKey(const Key('signed-in-message')), findsNothing);
    expect(find.text('result: ready'), findsOneWidget);
  });

  testWidgets('a wrong password shows a plain message', (tester) async {
    final backend = FakeAccountBackend()
      ..nextError = const AccountException(
        'That email and password don’t match.',
      );
    final controller = await startController(backend);
    await pumpHarness(tester, controller);

    await tester.tap(find.text('Post a sale'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-email')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('account-email-field')),
      'pat@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('account-password-field')),
      'nope',
    );
    await tapSubmit(tester);

    expect(find.text('That email and password don’t match.'), findsOneWidget);
    expect(controller.isSignedIn, isFalse);
  });

  testWidgets('a ready account skips straight to posting', (tester) async {
    final controller = await startController(
      FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          providers: {AccountProvider.google},
        ),
        displayName: 'Pat',
      ),
    );
    await pumpHarness(tester, controller);

    await tester.tap(find.text('Post a sale'));
    await tester.pumpAndSettle();

    expect(find.text('result: ready'), findsOneWidget);
  });

  group('account settings', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      AccountController controller,
    ) {
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [AccountSettingsSection(accountController: controller)],
            ),
          ),
        ),
      );
    }

    testWidgets('visitors are offered sign-in', (tester) async {
      final controller = await startController(FakeAccountBackend());
      await pumpSettings(tester, controller);

      expect(find.text('Sign in or create an account'), findsOneWidget);
      expect(find.byKey(const Key('account-sign-out')), findsNothing);
    });

    testWidgets('signing in from Settings confirms with a pop-up', (
      tester,
    ) async {
      // A returning seller who already has a public name.
      final backend = FakeAccountBackend(displayName: 'Pat');
      final controller = await startController(backend);
      await pumpSettings(tester, controller);

      await tester.tap(find.byKey(const Key('account-sign-in-tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('account-google')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('signed-in-message')), findsOneWidget);
      expect(find.text('You’re signed in'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signed-in-message')), findsNothing);
      expect(find.text('Pat'), findsOneWidget);
    });

    testWidgets('signed-in people see their name and can sign out', (
      tester,
    ) async {
      final backend = FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          email: 'pat@example.com',
          providers: {AccountProvider.apple},
        ),
        displayName: 'Pat',
      );
      final controller = await startController(backend);
      await pumpSettings(tester, controller);

      expect(find.text('Pat'), findsOneWidget);
      expect(find.text('pat@example.com'), findsOneWidget);

      final gate = backend.signOutGate = Completer<void>();
      await tester.tap(find.byKey(const Key('account-sign-out')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pump();

      // The same pop-up shows progress, then the result.
      expect(find.text('Signing out…'), findsOneWidget);
      final spinner = tester.getSize(
        find.byKey(const Key('sign-out-progress')),
      );
      expect(spinner.width, spinner.height);
      expect(find.byType(AlertDialog), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(controller.isSignedIn, isFalse);
      expect(find.text('Sign in or create an account'), findsOneWidget);
      expect(find.byKey(const Key('signed-out-message')), findsOneWidget);
      expect(find.text('You’re signed out'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('signed-out-message')), findsNothing);
    });

    testWidgets('deleting an email account confirms the password first', (
      tester,
    ) async {
      final backend = FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          email: 'pat@example.com',
          emailVerified: true,
          providers: {AccountProvider.email},
        ),
        displayName: 'Pat',
      );
      final controller = await startController(backend);
      await pumpSettings(tester, controller);

      await tester.tap(find.byKey(const Key('account-delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('every sale you’ve posted'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('account-delete-password')),
        'correct horse',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();

      expect(backend.reauthPassword, 'correct horse');
      expect(backend.deleted, isTrue);
      expect(controller.isSignedIn, isFalse);
      expect(find.text('Your account and sales were deleted.'), findsOneWidget);
    });

    testWidgets('canceling the identity check deletes nothing', (tester) async {
      final backend = FakeAccountBackend(
        user: const AccountUser(
          uid: 'u1',
          isAnonymous: false,
          providers: {AccountProvider.google},
        ),
        displayName: 'Pat',
      )..nextError = const AccountCanceled();
      final controller = await startController(backend);
      await pumpSettings(tester, controller);

      await tester.tap(find.byKey(const Key('account-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete account'));
      await tester.pumpAndSettle();

      expect(backend.deleted, isFalse);
      expect(controller.isSignedIn, isTrue);
    });
  });

  testWidgets('sale pages show who posted the sale', (tester) async {
    final start = DateTime(2026, 10, 24, 8);
    final sale = Sale(
      id: 'sale-1',
      title: 'Maple Street sale',
      address: '50 W Main St, Rexburg, ID 83440',
      time: 'Sat 8 AM–2 PM',
      description: 'Tools, toys, and a couch.',
      categories: const ['Tools'],
      color: buymourGreen,
      pinAlignment: Alignment.center,
      latitude: 43.82,
      longitude: -111.79,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 6)),
      organizerName: 'Maple St. Neighbors',
    );
    await tester.pumpWidget(MaterialApp(home: SaleDetailScreen(sale: sale)));

    expect(find.text('Posted by Maple St. Neighbors'), findsOneWidget);
  });

  test('sales keep the organizer name through Firestore', () {
    final start = DateTime.utc(2026, 10, 24, 14);
    final data = Sale.fromMap({
      'title': 'Maple Street sale',
      'address': '50 W Main St',
      'timeLabel': 'Sat',
      'description': 'Tools and toys.',
      'categories': ['Tools'],
      'startsAt': Timestamp.fromDate(start),
      'endsAt': Timestamp.fromDate(start.add(const Duration(hours: 6))),
      'organizerName': 'Pat',
    }).toFirestore('u1', organizerName: 'Pat', includeCreatedAt: false);
    expect(data['organizerName'], 'Pat');
    expect(Sale.fromMap(data).organizerName, 'Pat');
  });

  testWidgets('the welcome screen leads with browsing', (tester) async {
    var browsed = false;
    var signIn = false;
    await tester.pumpWidget(
      MaterialApp(
        home: WelcomeScreen(
          onBrowse: () => browsed = true,
          onSignIn: () => signIn = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Welcome to BuyMour'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('You only need an account to post a sale.'),
      200,
    );
    expect(
      find.text('You only need an account to post a sale.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('welcome-browse')));
    expect(browsed, isTrue);
    await tester.ensureVisible(find.byKey(const Key('welcome-sign-in')));
    await tester.tap(find.byKey(const Key('welcome-sign-in')));
    expect(signIn, isTrue);
  });
}
