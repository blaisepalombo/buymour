import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'firebase_options.dart';

const minDisplayNameLength = 2;
const maxDisplayNameLength = 40;
const minPasswordLength = 8;

// Mirrors the posting limits in firestore.rules.
const maxSalesPerWindow = 10;
const postingWindow = Duration(days: 1);
const minTimeBetweenPosts = Duration(minutes: 1);

String? displayNameError(String value) {
  final name = value.trim();
  if (name.length < minDisplayNameLength) {
    return 'Enter at least $minDisplayNameLength characters.';
  }
  if (name.length > maxDisplayNameLength) {
    return 'Use $maxDisplayNameLength characters or fewer.';
  }
  return null;
}

String? emailError(String value) {
  final email = value.trim();
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
    return 'Enter a valid email address.';
  }
  return null;
}

String? passwordError(String value) {
  if (value.length < minPasswordLength) {
    return 'Use at least $minPasswordLength characters.';
  }
  return null;
}

enum AccountProvider { apple, google, email }

class AccountUser {
  const AccountUser({
    required this.uid,
    required this.isAnonymous,
    this.email,
    this.emailVerified = false,
    this.providers = const {},
    this.providerDisplayName,
  });

  final String uid;
  final bool isAnonymous;
  final String? email;
  final bool emailVerified;
  final Set<AccountProvider> providers;

  /// The name Apple or Google shared, used to prefill the display name.
  final String? providerDisplayName;

  /// Google and Apple confirm the email for us; password accounts must verify.
  bool get isVerified =>
      !isAnonymous &&
      (emailVerified ||
          providers.contains(AccountProvider.google) ||
          providers.contains(AccountProvider.apple));

  bool get needsEmailVerification => !isAnonymous && !isVerified;
}

/// An error whose message can be shown to people as-is.
class AccountException implements Exception {
  const AccountException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thrown when someone closes a sign-in sheet; nothing needs to be shown.
class AccountCanceled implements Exception {
  const AccountCanceled();
}

/// Everything BuyMour needs from Firebase to manage accounts. Tests swap in a
/// fake so screens can be exercised without Firebase.
abstract class AccountBackend {
  AccountUser? get currentUser;
  Stream<AccountUser?> userChanges();
  Future<void> signInWithProvider(AccountProvider provider);
  Future<void> signInWithEmail(String email, String password);
  Future<void> createEmailAccount(String email, String password);
  Future<void> sendPasswordReset(String email);
  Future<void> sendEmailVerification();
  Future<void> reloadUser();
  Future<void> reauthenticate({String? password});
  Future<void> signOut();
  Future<String?> loadDisplayName();
  Future<void> saveDisplayName(String name);
  Future<void> deleteAccountAndData();
}

class AccountController extends ChangeNotifier {
  AccountController(this.backend);

  static AccountController instance = AccountController(
    FirebaseAccountBackend(),
  );

  final AccountBackend backend;
  StreamSubscription<AccountUser?>? _subscription;
  AccountUser? _user;
  String? _displayName;
  bool _profileLoaded = false;

  AccountUser? get user => _user;
  String? get displayName => _displayName;
  bool get profileLoaded => _profileLoaded;
  bool get isSignedIn => _user != null && !_user!.isAnonymous;

  /// Posting needs a verified account with a public display name.
  bool get canPost =>
      isSignedIn &&
      _user!.isVerified &&
      (_displayName?.trim().isNotEmpty ?? false);

  Future<void> start() async {
    _user = backend.currentUser;
    await _loadProfile();
    await _subscription?.cancel();
    _subscription = backend.userChanges().listen((nextUser) async {
      final changedAccount = nextUser?.uid != _user?.uid;
      _user = nextUser;
      if (changedAccount) {
        _displayName = null;
        _profileLoaded = false;
        notifyListeners();
        await _loadProfile();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _loadProfile() async {
    if (!isSignedIn) {
      _displayName = null;
      _profileLoaded = true;
      return;
    }
    try {
      _displayName = await backend.loadDisplayName();
    } catch (error) {
      debugPrint('Could not load profile: $error');
    }
    _profileLoaded = true;
  }

  Future<void> _afterSignIn() async {
    _user = backend.currentUser;
    _displayName = null;
    await _loadProfile();
    notifyListeners();
  }

  Future<void> signInWithProvider(AccountProvider provider) async {
    await backend.signInWithProvider(provider);
    await _afterSignIn();
  }

  Future<void> signInWithEmail(String email, String password) async {
    await backend.signInWithEmail(email.trim(), password);
    await _afterSignIn();
  }

  Future<void> createEmailAccount(String email, String password) async {
    await backend.createEmailAccount(email.trim(), password);
    await _afterSignIn();
  }

  Future<void> sendPasswordReset(String email) =>
      backend.sendPasswordReset(email.trim());

  Future<void> sendEmailVerification() => backend.sendEmailVerification();

  Future<void> refreshVerification() async {
    await backend.reloadUser();
    _user = backend.currentUser;
    notifyListeners();
  }

  Future<void> saveDisplayName(String name) async {
    final trimmed = name.trim();
    await backend.saveDisplayName(trimmed);
    _displayName = trimmed;
    notifyListeners();
  }

  Future<void> reauthenticate({String? password}) =>
      backend.reauthenticate(password: password);

  Future<void> signOut() async {
    await backend.signOut();
    _user = backend.currentUser;
    _displayName = null;
    notifyListeners();
  }

  Future<void> deleteAccount() async {
    await backend.deleteAccountAndData();
    _user = backend.currentUser;
    _displayName = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

String accountErrorMessage(Object error) {
  if (error is AccountException) return error.message;
  if (error is FirebaseAuthException) {
    return switch (error.code) {
      'email-already-in-use' || 'credential-already-in-use' =>
        'An account already uses this email. Sign in instead.',
      'invalid-email' => 'Enter a valid email address.',
      'weak-password' => 'Use at least $minPasswordLength characters.',
      'wrong-password' ||
      'invalid-credential' ||
      'user-not-found' ||
      'INVALID_LOGIN_CREDENTIALS' => 'That email and password don’t match.',
      'too-many-requests' =>
        'Too many attempts. Wait a few minutes and try again.',
      'network-request-failed' =>
        'You’re offline. Check your connection and try again.',
      'operation-not-allowed' => 'This sign-in option isn’t turned on yet.',
      'requires-recent-login' =>
        'For your security, confirm it’s you and try again.',
      'user-disabled' =>
        'This account has been turned off. Email beta@buymour.com for help.',
      'account-exists-with-different-credential' =>
        'This email already uses another sign-in option. Use the one you chose before.',
      _ => 'Something went wrong. Please try again.',
    };
  }
  if (error is FirebaseException && error.code == 'permission-denied') {
    return 'BuyMour couldn’t save that. Check your account and try again.';
  }
  return 'Something went wrong. Please try again.';
}

bool _isCancel(Object error) {
  if (error is AccountCanceled) return true;
  if (error is GoogleSignInException) {
    return error.code == GoogleSignInExceptionCode.canceled ||
        error.code == GoogleSignInExceptionCode.interrupted;
  }
  if (error is FirebaseAuthException) {
    return const {
      'canceled',
      'cancelled',
      'web-context-canceled',
      'web-context-cancelled',
      'popup-closed-by-user',
      'cancelled-popup-request',
      'user-cancelled',
    }.contains(error.code);
  }
  return false;
}

class FirebaseAccountBackend implements AccountBackend {
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;

  static bool _googleReady = false;

  static AccountUser? fromFirebaseUser(User? user) {
    if (user == null) return null;
    final providers = <AccountProvider>{};
    for (final info in user.providerData) {
      switch (info.providerId) {
        case 'google.com':
          providers.add(AccountProvider.google);
        case 'apple.com':
          providers.add(AccountProvider.apple);
        case 'password':
          providers.add(AccountProvider.email);
      }
    }
    String? sharedName = user.displayName;
    for (final info in user.providerData) {
      sharedName ??= info.displayName;
    }
    return AccountUser(
      uid: user.uid,
      isAnonymous: user.isAnonymous,
      email: user.email,
      emailVerified: user.emailVerified,
      providers: providers,
      providerDisplayName: sharedName,
    );
  }

  @override
  AccountUser? get currentUser => fromFirebaseUser(_auth.currentUser);

  @override
  Stream<AccountUser?> userChanges() =>
      _auth.userChanges().map(fromFirebaseUser);

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (_isCancel(error)) throw const AccountCanceled();
      rethrow;
    }
  }

  /// New claims such as a verified email only reach security rules after the
  /// ID token refreshes.
  Future<void> _refreshToken() async {
    await _auth.currentUser?.getIdToken(true);
  }

  static bool _alreadyInUse(FirebaseAuthException error) =>
      error.code == 'credential-already-in-use' ||
      error.code == 'email-already-in-use';

  static AuthProvider _webProvider(AccountProvider provider) =>
      provider == AccountProvider.apple
      ? (AppleAuthProvider()
          ..addScope('email')
          ..addScope('name'))
      : (GoogleAuthProvider()..addScope('email'));

  Future<AuthCredential> _googleCredential() async {
    final signIn = GoogleSignIn.instance;
    if (!_googleReady) {
      const webClientId = String.fromEnvironment(
        'BUYMOUR_GOOGLE_WEB_CLIENT_ID',
      );
      const iosClientId = String.fromEnvironment(
        'BUYMOUR_GOOGLE_IOS_CLIENT_ID',
      );
      final configuredIosClientId =
          DefaultFirebaseOptions.ios.iosClientId ??
          (iosClientId.isEmpty ? null : iosClientId);
      // Google's iOS SDK crashes without a client ID and URL scheme, so fail
      // politely until docs/BETA_SECURITY.md's setup is done.
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          configuredIosClientId == null) {
        throw const AccountException(
          'Google sign-in isn’t ready on iPhone yet. Use Apple or email for now.',
        );
      }
      await signIn.initialize(
        clientId: defaultTargetPlatform == TargetPlatform.iOS
            ? configuredIosClientId
            : null,
        serverClientId: webClientId.isEmpty ? null : webClientId,
      );
      _googleReady = true;
    }
    final account = await signIn.authenticate();
    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw const AccountException(
        'Google sign-in didn’t finish. Please try again.',
      );
    }
    return GoogleAuthProvider.credential(idToken: idToken);
  }

  /// Keeps the same user ID when a visitor creates an account, so anything
  /// they made while browsing stays theirs. If the account already exists,
  /// signs in to it instead.
  Future<void> _linkOrSignIn(AuthCredential credential) async {
    final current = _auth.currentUser;
    if (current != null && current.isAnonymous) {
      try {
        await current.linkWithCredential(credential);
        return;
      } on FirebaseAuthException catch (error) {
        if (!_alreadyInUse(error)) rethrow;
      }
    }
    await _auth.signInWithCredential(credential);
  }

  @override
  Future<void> signInWithProvider(AccountProvider provider) async {
    await _guard(() async {
      final current = _auth.currentUser;
      final upgrading = current != null && current.isAnonymous;
      if (kIsWeb) {
        final webProvider = _webProvider(provider);
        if (upgrading) {
          try {
            await current.linkWithPopup(webProvider);
          } on FirebaseAuthException catch (error) {
            final credential = error.credential;
            if (!_alreadyInUse(error) || credential == null) rethrow;
            await _auth.signInWithCredential(credential);
          }
        } else {
          await _auth.signInWithPopup(webProvider);
        }
        return;
      }

      if (provider == AccountProvider.google) {
        await _linkOrSignIn(await _googleCredential());
        return;
      }

      final apple = AppleAuthProvider()
        ..addScope('email')
        ..addScope('name');
      if (upgrading) {
        try {
          await current.linkWithProvider(apple);
        } on FirebaseAuthException catch (error) {
          final credential = error.credential;
          if (!_alreadyInUse(error) || credential == null) rethrow;
          await _auth.signInWithCredential(credential);
        }
      } else {
        await _auth.signInWithProvider(apple);
      }
    });
    await _refreshToken();
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    await _auth.signInWithEmailAndPassword(email: email, password: password);
    await _refreshToken();
  }

  @override
  Future<void> createEmailAccount(String email, String password) async {
    final current = _auth.currentUser;
    if (current != null && current.isAnonymous) {
      await current.linkWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
    } else {
      await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    }
    await _auth.currentUser?.sendEmailVerification();
  }

  @override
  Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: email);

  @override
  Future<void> sendEmailVerification() async {
    await _auth.currentUser?.sendEmailVerification();
  }

  @override
  Future<void> reloadUser() async {
    await _auth.currentUser?.reload();
    await _refreshToken();
  }

  @override
  Future<void> reauthenticate({String? password}) async {
    final user = _auth.currentUser;
    final account = fromFirebaseUser(user);
    if (user == null || account == null || account.isAnonymous) return;

    await _guard(() async {
      if (account.providers.contains(AccountProvider.email) &&
          password != null) {
        await user.reauthenticateWithCredential(
          EmailAuthProvider.credential(
            email: user.email ?? '',
            password: password,
          ),
        );
        return;
      }
      final provider = account.providers.contains(AccountProvider.apple)
          ? AccountProvider.apple
          : AccountProvider.google;
      if (kIsWeb) {
        await user.reauthenticateWithPopup(_webProvider(provider));
      } else if (provider == AccountProvider.google) {
        await user.reauthenticateWithCredential(await _googleCredential());
      } else {
        await user.reauthenticateWithProvider(AppleAuthProvider());
      }
    });
  }

  Future<void> _signOutOfGoogle() async {
    if (kIsWeb || !_googleReady) return;
    try {
      await GoogleSignIn.instance.signOut();
    } catch (error) {
      debugPrint('Could not sign out of Google: $error');
    }
  }

  /// Signing out returns to an anonymous visitor so browsing keeps working.
  @override
  Future<void> signOut() async {
    await _signOutOfGoogle();
    await _auth.signOut();
    await _auth.signInAnonymously();
  }

  DocumentReference<Map<String, dynamic>> _profile(String uid) =>
      _db.collection('users').doc(uid);

  @override
  Future<String?> loadDisplayName() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return null;
    final snapshot = await _profile(user.uid).get();
    return snapshot.data()?['displayName'] as String?;
  }

  @override
  Future<void> saveDisplayName(String name) async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) {
      throw const AccountException('Sign in to choose a display name.');
    }
    await _profile(
      user.uid,
    ).set({'displayName': name}, SetOptions(merge: true));
    // Keep the name on existing sales in step with the profile.
    final sales = await _db
        .collection('sales')
        .where('ownerId', isEqualTo: user.uid)
        .get();
    for (final sale in sales.docs) {
      try {
        await sale.reference.update({'organizerName': name});
      } catch (error) {
        debugPrint('Could not update the name on sale ${sale.id}: $error');
      }
    }
  }

  Future<void> _deleteStorageFolder(Reference folder) async {
    final listing = await folder.listAll();
    for (final item in listing.items) {
      await item.delete();
    }
    for (final prefix in listing.prefixes) {
      await _deleteStorageFolder(prefix);
    }
  }

  @override
  Future<void> deleteAccountAndData() async {
    final user = _auth.currentUser;
    if (user == null || user.isAnonymous) return;

    final sales = await _db
        .collection('sales')
        .where('ownerId', isEqualTo: user.uid)
        .get();
    for (final sale in sales.docs) {
      await sale.reference.delete();
    }
    try {
      await _deleteStorageFolder(
        FirebaseStorage.instance.ref('salePhotos/${user.uid}'),
      );
    } catch (error) {
      debugPrint('Could not delete every sale photo: $error');
    }
    final saves = await _profile(user.uid).collection('savedSales').get();
    for (final save in saves.docs) {
      await save.reference.delete();
    }
    await _profile(user.uid).delete();
    await user.delete();
    await _signOutOfGoogle();
    await _auth.signInAnonymously();
  }
}

/// Stamps the owner's profile and creates the sale in one batch, which is
/// what the security rules require for every new sale.
Future<void> createSaleWithPostingStamp({
  required FirebaseFirestore firestore,
  required String uid,
  required DocumentReference<Map<String, dynamic>> saleReference,
  required Map<String, dynamic> saleData,
  DateTime? now,
}) async {
  final profileReference = firestore.collection('users').doc(uid);
  final profile = (await profileReference.get()).data() ?? const {};
  final stamp = postingStampFor(
    profile,
    saleReference.id,
    now ?? DateTime.now(),
  );
  final batch = firestore.batch()
    ..set(profileReference, stamp, SetOptions(merge: true))
    ..set(saleReference, saleData);
  await batch.commit();
}

/// The profile fields a new sale writes, or an [AccountException] when the
/// posting limit has been reached. The server timestamps are checked again by
/// the rules; the local clock only decides which message to show.
Map<String, dynamic> postingStampFor(
  Map<String, dynamic> profile,
  String saleId,
  DateTime now,
) {
  final lastPostAt = (profile['lastPostAt'] as Timestamp?)?.toDate();
  if (lastPostAt != null && now.difference(lastPostAt) < minTimeBetweenPosts) {
    throw const AccountException(
      'You just posted a sale. Wait a minute before posting another.',
    );
  }

  final windowStart = (profile['windowStart'] as Timestamp?)?.toDate();
  final postsInWindow = (profile['postsInWindow'] as num?)?.toInt() ?? 0;
  // A small margin keeps a fast device clock from restarting the window
  // before the server agrees it has ended.
  final windowEnded =
      windowStart == null ||
      now.difference(windowStart) > postingWindow + const Duration(minutes: 5);

  if (windowEnded) {
    return {
      'lastPostAt': FieldValue.serverTimestamp(),
      'lastSaleId': saleId,
      'windowStart': FieldValue.serverTimestamp(),
      'postsInWindow': 1,
    };
  }
  if (postsInWindow >= maxSalesPerWindow) {
    throw const AccountException(
      'You’ve posted $maxSalesPerWindow sales today. Try again tomorrow.',
    );
  }
  return {
    'lastPostAt': FieldValue.serverTimestamp(),
    'lastSaleId': saleId,
    'postsInWindow': postsInWindow + 1,
  };
}

// ---------------------------------------------------------------------------
// Screens
// ---------------------------------------------------------------------------

/// Makes sure the person can post: signed in, verified, and named. Walks them
/// through whatever is missing and returns true once they're ready.
Future<bool> ensurePostingAccount(
  BuildContext context, {
  AccountController? controller,
}) async {
  final account = controller ?? AccountController.instance;
  if (account.canPost) return true;
  final ready = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AccountFlowScreen(
        controller: account,
        reason: AccountFlowReason.posting,
      ),
    ),
  );
  return ready == true && account.canPost;
}

Future<void> openAccountSignIn(
  BuildContext context, {
  AccountController? controller,
}) async {
  final account = controller ?? AccountController.instance;
  final finished = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => AccountFlowScreen(
        controller: account,
        reason: AccountFlowReason.signIn,
      ),
    ),
  );
  if (finished == true && account.canPost && context.mounted) {
    await showAccountStatusDialog(
      context,
      key: const Key('signed-in-message'),
      title: 'You’re signed in',
      message: 'Your sales are tied to your account now.',
    );
  }
}

/// A centered pop-up confirming a sign-in or sign-out.
Future<void> showAccountStatusDialog(
  BuildContext context, {
  Key? key,
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      final colorScheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        key: key,
        icon: Icon(
          Icons.check_circle_rounded,
          size: 56,
          color: colorScheme.primary,
        ),
        title: Text(title, textAlign: TextAlign.center),
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            height: 1.4,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(dialogContext),
            style: FilledButton.styleFrom(minimumSize: const Size(140, 48)),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}

enum AccountFlowReason { posting, signIn }

/// One screen that shows the next missing step: sign in, verify email, then
/// pick a display name.
class AccountFlowScreen extends StatelessWidget {
  const AccountFlowScreen({
    super.key,
    required this.controller,
    required this.reason,
  });

  final AccountController controller;
  final AccountFlowReason reason;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final user = controller.user;
        final Widget step;
        final String title;
        if (!controller.isSignedIn) {
          title = reason == AccountFlowReason.posting
              ? 'Sign in to post'
              : 'Sign in';
          step = _SignInStep(controller: controller, reason: reason);
        } else if (user!.needsEmailVerification) {
          title = 'Verify your email';
          step = _VerifyEmailStep(controller: controller);
        } else if (!controller.profileLoaded) {
          title = 'Your account';
          step = const Center(child: CircularProgressIndicator());
        } else if ((controller.displayName ?? '').isEmpty) {
          title = 'Your public name';
          step = DisplayNameForm(
            controller: controller,
            onSaved: () => Navigator.of(context).pop(true),
          );
        } else {
          // All set: close the flow. Signing in from Settings or the welcome
          // screen then confirms with a pop-up; posting carries straight on.
          title = 'You’re signed in';
          step = const Center(child: CircularProgressIndicator());
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted &&
                (ModalRoute.of(context)?.isCurrent ?? false)) {
              Navigator.of(context).pop(true);
            }
          });
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(title),
            leading: IconButton(
              tooltip: 'Close',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(controller.canPost),
            ),
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: step,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 44, color: colorScheme.primary),
        const SizedBox(height: 14),
        Text(
          title,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 8),
        Text(
          text,
          style: TextStyle(
            fontSize: 16,
            height: 1.45,
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, color: colorScheme.error, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: colorScheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SignInStep extends StatefulWidget {
  const _SignInStep({required this.controller, required this.reason});

  final AccountController controller;
  final AccountFlowReason reason;

  @override
  State<_SignInStep> createState() => _SignInStepState();
}

class _SignInStepState extends State<_SignInStep> {
  bool busy = false;
  bool showEmail = false;
  String? error;

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on AccountCanceled {
      // Closing the sign-in sheet isn't an error.
    } catch (caught) {
      debugPrint('Sign-in failed: $caught');
      if (mounted) setState(() => error = accountErrorMessage(caught));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (showEmail) {
      return EmailSignInForm(
        controller: widget.controller,
        onBack: () => setState(() => showEmail = false),
      );
    }
    final posting = widget.reason == AccountFlowReason.posting;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        _StepHeader(
          icon: Icons.storefront_outlined,
          title: posting ? 'Create an account to post' : 'Sign in to BuyMour',
          text: posting
              ? 'Your account keeps your sales safe and lets you manage them from any device. Shoppers can keep browsing without one.'
              : 'Keep your sales on every device. Browsing never needs an account.',
        ),
        const SizedBox(height: 26),
        FilledButton.icon(
          key: const Key('account-apple'),
          onPressed: busy
              ? null
              : () => run(
                  () => widget.controller.signInWithProvider(
                    AccountProvider.apple,
                  ),
                ),
          icon: const Icon(Icons.apple),
          label: const Text('Continue with Apple'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const Key('account-google'),
          onPressed: busy
              ? null
              : () => run(
                  () => widget.controller.signInWithProvider(
                    AccountProvider.google,
                  ),
                ),
          icon: const Icon(Icons.g_mobiledata, size: 30),
          label: const Text('Continue with Google'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const Key('account-email'),
          onPressed: busy ? null : () => setState(() => showEmail = true),
          icon: const Icon(Icons.email_outlined),
          label: const Text('Continue with email'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.only(top: 18),
            child: Center(child: CircularProgressIndicator()),
          ),
        if (error != null) _ErrorText(error!),
        const SizedBox(height: 22),
        Text(
          'Your name and sales are public. Your email stays private.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

class EmailSignInForm extends StatefulWidget {
  const EmailSignInForm({
    super.key,
    required this.controller,
    required this.onBack,
  });

  final AccountController controller;
  final VoidCallback onBack;

  @override
  State<EmailSignInForm> createState() => _EmailSignInFormState();
}

class _EmailSignInFormState extends State<EmailSignInForm> {
  final formKey = GlobalKey<FormState>();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();
  bool creating = true;
  bool busy = false;
  bool hidePassword = true;
  String? error;
  String? notice;

  @override
  void dispose() {
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (!formKey.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      if (creating) {
        await widget.controller.createEmailAccount(
          emailController.text,
          passwordController.text,
        );
      } else {
        await widget.controller.signInWithEmail(
          emailController.text,
          passwordController.text,
        );
      }
    } catch (caught) {
      debugPrint('Email sign-in failed: $caught');
      if (mounted) setState(() => error = accountErrorMessage(caught));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resetPassword() async {
    final problem = emailError(emailController.text);
    if (problem != null) {
      setState(() => error = 'Enter your email above, then tap reset.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      await widget.controller.sendPasswordReset(emailController.text);
      if (mounted) {
        setState(
          () => notice =
              'If that email has an account, a reset link is on its way.',
        );
      }
    } catch (caught) {
      if (mounted) setState(() => error = accountErrorMessage(caught));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Form(
      key: formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: busy ? null : widget.onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Other options'),
            ),
          ),
          const SizedBox(height: 8),
          _StepHeader(
            icon: Icons.email_outlined,
            title: creating ? 'Create an account' : 'Welcome back',
            text: creating
                ? 'We’ll send a link to confirm your email before you post.'
                : 'Sign in with the email you used before.',
          ),
          const SizedBox(height: 22),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('New account')),
              ButtonSegment(value: false, label: Text('Sign in')),
            ],
            selected: {creating},
            onSelectionChanged: busy
                ? null
                : (selection) => setState(() {
                    creating = selection.first;
                    error = null;
                    notice = null;
                  }),
          ),
          const SizedBox(height: 18),
          TextFormField(
            key: const Key('account-email-field'),
            controller: emailController,
            enabled: !busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Email',
              prefixIcon: Icon(Icons.alternate_email),
            ),
            validator: (value) => emailError(value ?? ''),
          ),
          const SizedBox(height: 14),
          TextFormField(
            key: const Key('account-password-field'),
            controller: passwordController,
            enabled: !busy,
            obscureText: hidePassword,
            autofillHints: [
              creating ? AutofillHints.newPassword : AutofillHints.password,
            ],
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => submit(),
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: creating
                  ? 'At least $minPasswordLength characters'
                  : null,
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: hidePassword ? 'Show password' : 'Hide password',
                onPressed: () => setState(() => hidePassword = !hidePassword),
                icon: Icon(
                  hidePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
            validator: (value) => creating ? passwordError(value ?? '') : null,
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const Key('account-email-submit'),
            onPressed: busy ? null : submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: busy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Text(creating ? 'Create account' : 'Sign in'),
          ),
          if (!creating)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: busy ? null : resetPassword,
                child: const Text('Forgot password?'),
              ),
            ),
          if (error != null) _ErrorText(error!),
          if (notice != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  notice!,
                  style: TextStyle(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _VerifyEmailStep extends StatefulWidget {
  const _VerifyEmailStep({required this.controller});

  final AccountController controller;

  @override
  State<_VerifyEmailStep> createState() => _VerifyEmailStepState();
}

class _VerifyEmailStepState extends State<_VerifyEmailStep> {
  bool busy = false;
  String? message;
  bool messageIsError = false;

  Future<void> check() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await widget.controller.refreshVerification();
      if (mounted &&
          (widget.controller.user?.needsEmailVerification ?? false)) {
        setState(() {
          message =
              'Not verified yet. Open the link in the email, then try again.';
          messageIsError = true;
        });
      }
    } catch (caught) {
      if (mounted) {
        setState(() {
          message = accountErrorMessage(caught);
          messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resend() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await widget.controller.sendEmailVerification();
      if (mounted) {
        setState(() {
          message = 'Sent. Check your inbox and spam folder.';
          messageIsError = false;
        });
      }
    } catch (caught) {
      if (mounted) {
        setState(() {
          message = accountErrorMessage(caught);
          messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.controller.user?.email ?? 'your email';
    final colorScheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        _StepHeader(
          icon: Icons.mark_email_unread_outlined,
          title: 'Check your inbox',
          text:
              'We sent a link to $email. Open it to confirm your email, then come back here.',
        ),
        const SizedBox(height: 24),
        FilledButton(
          key: const Key('account-verified'),
          onPressed: busy ? null : check,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: const Text('I’ve verified my email'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: busy ? null : resend,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          child: const Text('Send the link again'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: busy ? null : widget.controller.signOut,
          child: const Text('Use a different account'),
        ),
        if (message != null)
          messageIsError
              ? _ErrorText(message!)
              : Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      message!,
                      style: TextStyle(
                        color: colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
      ],
    );
  }
}

/// Asks for, or edits, the name shown on someone's sales.
class DisplayNameForm extends StatefulWidget {
  const DisplayNameForm({
    super.key,
    required this.controller,
    required this.onSaved,
    this.editing = false,
  });

  final AccountController controller;
  final VoidCallback onSaved;
  final bool editing;

  @override
  State<DisplayNameForm> createState() => _DisplayNameFormState();
}

class _DisplayNameFormState extends State<DisplayNameForm> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController nameController;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    final suggested =
        widget.controller.displayName ??
        widget.controller.user?.providerDisplayName ??
        '';
    nameController = TextEditingController(
      text: suggested.length > maxDisplayNameLength
          ? suggested.substring(0, maxDisplayNameLength)
          : suggested,
    );
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.controller.saveDisplayName(nameController.text);
      // Saving can swap this form out of the account flow before the await
      // returns, so finish the flow even if this widget is gone.
      widget.onSaved();
    } catch (caught) {
      debugPrint('Could not save display name: $caught');
      if (mounted) setState(() => error = accountErrorMessage(caught));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _StepHeader(
            icon: Icons.badge_outlined,
            title: widget.editing
                ? 'Change your public name'
                : 'What should shoppers see?',
            text:
                'This name appears on your sales. Use your first name, a nickname, or a group like “Maple St. Neighbors.”',
          ),
          const SizedBox(height: 22),
          TextFormField(
            key: const Key('account-display-name'),
            controller: nameController,
            enabled: !busy,
            maxLength: maxDisplayNameLength,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.name],
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => save(),
            decoration: const InputDecoration(
              labelText: 'Public name',
              prefixIcon: Icon(Icons.person_outline),
            ),
            validator: (value) => displayNameError(value ?? ''),
          ),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('account-display-name-save'),
            onPressed: busy ? null : save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: busy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Text(widget.editing ? 'Save name' : 'Continue'),
          ),
          if (error != null) _ErrorText(error!),
        ],
      ),
    );
  }
}

class EditDisplayNameScreen extends StatelessWidget {
  const EditDisplayNameScreen({super.key, required this.controller});

  final AccountController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Public name')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: DisplayNameForm(
              controller: controller,
              editing: true,
              onSaved: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings card: sign-in prompt for visitors, account details otherwise.
class AccountSettingsSection extends StatelessWidget {
  const AccountSettingsSection({super.key, this.accountController});

  final AccountController? accountController;

  AccountController get controller =>
      accountController ?? AccountController.instance;

  Future<void> confirmSignOut(BuildContext context) {
    // One pop-up from start to finish: asks, shows progress, then confirms.
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SignOutDialog(controller: controller),
    );
  }

  Future<void> confirmDelete(BuildContext context) async {
    final usesPassword =
        controller.user?.providers.contains(AccountProvider.email) ?? false;
    // The dialog owns its text field, so nothing is disposed mid-animation.
    final password = await showDialog<String>(
      context: context,
      builder: (_) => _DeleteAccountDialog(usesPassword: usesPassword),
    );
    if (password == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await controller.reauthenticate(password: usesPassword ? password : null);
      await controller.deleteAccount();
      messenger.showSnackBar(
        const SnackBar(content: Text('Your account and sales were deleted.')),
      );
    } on AccountCanceled {
      // They backed out of confirming; nothing was deleted.
    } catch (error) {
      debugPrint('Could not delete account: $error');
      messenger.showSnackBar(
        SnackBar(content: Text(accountErrorMessage(error))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final colorScheme = Theme.of(context).colorScheme;
        if (!controller.isSignedIn) {
          return Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              key: const Key('account-sign-in-tile'),
              leading: const Icon(Icons.account_circle_outlined),
              title: const Text(
                'Sign in or create an account',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Needed to post. Keeps your sales on every device.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openAccountSignIn(context, controller: controller),
            ),
          );
        }
        final user = controller.user!;
        return Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.account_circle, color: colorScheme.primary),
                title: Text(
                  controller.displayName ?? 'No public name yet',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(user.email ?? 'Signed in'),
              ),
              if (user.needsEmailVerification ||
                  (controller.displayName ?? '').isEmpty)
                ListTile(
                  leading: Icon(Icons.info_outline, color: colorScheme.error),
                  title: const Text('Finish setting up to post'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      openAccountSignIn(context, controller: controller),
                ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text('Public name'),
                subtitle: const Text('Shown on your sales'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        EditDisplayNameScreen(controller: controller),
                  ),
                ),
              ),
              ListTile(
                key: const Key('account-sign-out'),
                leading: const Icon(Icons.logout),
                title: const Text('Sign out'),
                onTap: () => confirmSignOut(context),
              ),
              ListTile(
                key: const Key('account-delete'),
                leading: Icon(
                  Icons.delete_forever_outlined,
                  color: colorScheme.error,
                ),
                title: Text(
                  'Delete account',
                  style: TextStyle(
                    color: colorScheme.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onTap: () => confirmDelete(context),
              ),
            ],
          ),
        );
      },
    );
  }
}

enum _SignOutStep { confirm, signingOut, done }

class _SignOutDialog extends StatefulWidget {
  const _SignOutDialog({required this.controller});

  final AccountController controller;

  @override
  State<_SignOutDialog> createState() => _SignOutDialogState();
}

class _SignOutDialogState extends State<_SignOutDialog> {
  var _step = _SignOutStep.confirm;
  String? _error;

  Future<void> _signOut() async {
    setState(() {
      _step = _SignOutStep.signingOut;
      _error = null;
    });
    try {
      await widget.controller.signOut();
      if (mounted) setState(() => _step = _SignOutStep.done);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _step = _SignOutStep.confirm;
        _error = accountErrorMessage(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final messageStyle = TextStyle(
      fontSize: 16,
      height: 1.4,
      color: colorScheme.onSurfaceVariant,
    );
    void close() => Navigator.pop(context);
    return PopScope(
      canPop: _step != _SignOutStep.signingOut,
      child: switch (_step) {
        _SignOutStep.confirm => AlertDialog(
          key: const Key('sign-out-dialog'),
          title: const Text('Sign out?', textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Your sales stay posted. Sign back in any time to manage them.',
                textAlign: TextAlign.center,
                style: messageStyle,
              ),
              if (_error != null) _ErrorText(_error!),
            ],
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(onPressed: close, child: const Text('Cancel')),
            FilledButton(onPressed: _signOut, child: const Text('Sign out')),
          ],
        ),
        _SignOutStep.signingOut => AlertDialog(
          key: const Key('sign-out-dialog'),
          // A plain spinner in the body; the dialog's icon slot would
          // stretch it sideways.
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              const SizedBox.square(
                dimension: 36,
                child: CircularProgressIndicator(key: Key('sign-out-progress')),
              ),
              const SizedBox(height: 20),
              Semantics(
                liveRegion: true,
                child: Text(
                  'Signing out…',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
        ),
        _SignOutStep.done => AlertDialog(
          key: const Key('signed-out-message'),
          icon: Icon(
            Icons.check_circle_rounded,
            size: 56,
            color: colorScheme.primary,
          ),
          title: Semantics(
            liveRegion: true,
            child: const Text('You’re signed out', textAlign: TextAlign.center),
          ),
          content: Text(
            'Your sales are still posted. Sign back in any time.',
            textAlign: TextAlign.center,
            style: messageStyle,
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            FilledButton(
              autofocus: true,
              onPressed: close,
              style: FilledButton.styleFrom(minimumSize: const Size(140, 48)),
              child: const Text('OK'),
            ),
          ],
        ),
      },
    );
  }
}

class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog({required this.usesPassword});

  final bool usesPassword;

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final passwordController = TextEditingController();

  @override
  void dispose() {
    passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Delete your account?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'This permanently deletes your account, your public name, and every sale you’ve posted, including photos. It can’t be undone.',
          ),
          if (widget.usesPassword) ...[
            const SizedBox(height: 16),
            TextField(
              key: const Key('account-delete-password'),
              controller: passwordController,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: 'Password',
                helperText: 'Confirm it’s you',
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(context, passwordController.text),
          child: const Text('Delete account'),
        ),
      ],
    );
  }
}
