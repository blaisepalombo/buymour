import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import 'accounts.dart';

/// Where a shopper's saved sales are kept. Tests swap in a fake.
abstract class SavedSalesStore {
  /// The IDs of the sales this user has saved, kept up to date.
  Stream<Set<String>> watch(String uid);
  Future<void> save(String uid, String saleId);
  Future<void> remove(String uid, String saleId);
}

/// Saves live at `users/{uid}/savedSales/{saleId}`, readable only by that
/// user (see firestore.rules).
class FirestoreSavedSalesStore implements SavedSalesStore {
  FirestoreSavedSalesStore([this._firestore]);

  final FirebaseFirestore? _firestore;

  CollectionReference<Map<String, dynamic>> _saves(String uid) =>
      (_firestore ?? FirebaseFirestore.instance)
          .collection('users')
          .doc(uid)
          .collection('savedSales');

  @override
  Stream<Set<String>> watch(String uid) => _saves(
    uid,
  ).snapshots().map((snapshot) => snapshot.docs.map((doc) => doc.id).toSet());

  @override
  Future<void> save(String uid, String saleId) =>
      _saves(uid).doc(saleId).set({'savedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> remove(String uid, String saleId) =>
      _saves(uid).doc(saleId).delete();
}

/// The sales the current shopper has saved. Works for guests too: everyone
/// browses as an anonymous user, and creating an account keeps the same ID.
class SavedSales extends ChangeNotifier {
  SavedSales(this.store);

  static SavedSales instance = SavedSales(FirestoreSavedSalesStore());

  final SavedSalesStore store;
  StreamSubscription<Set<String>>? _subscription;
  String? _uid;
  bool _isGuest = false;
  Set<String> _savedIds = {};

  /// Taps still being written, so the button changes right away.
  final _pending = <String, bool>{};

  /// Whether this device has already offered a guest an account for their
  /// saves. Set at startup from local storage; [onGuestNudgeShown] stores it.
  bool guestNudgeShown = false;
  void Function()? onGuestNudgeShown;

  Set<String> get ids => {
    ..._savedIds.where((id) => _pending[id] != false),
    ..._pending.entries.where((entry) => entry.value).map((entry) => entry.key),
  };

  bool isSaved(String? saleId) =>
      saleId != null && (_pending[saleId] ?? _savedIds.contains(saleId));

  /// Follows whoever is signed in. When a guest signs in to an account that
  /// already exists (a new user ID), their saves move to that account.
  void follow(AccountUser? user) {
    if (user?.uid == _uid) {
      _isGuest = user?.isAnonymous ?? false;
      return;
    }
    final carried = _isGuest && user != null && !user.isAnonymous
        ? ids
        : <String>{};
    unawaited(_subscription?.cancel());
    _subscription = null;
    _uid = user?.uid;
    _isGuest = user?.isAnonymous ?? false;
    _pending.clear();
    _savedIds = {...carried};
    if (user != null) {
      for (final saleId in carried) {
        store.save(user.uid, saleId).catchError((Object error) {
          debugPrint('Could not move saved sale $saleId: $error');
        });
      }
      _subscription = store.watch(user.uid).listen(
        (savedIds) {
          _savedIds = savedIds;
          notifyListeners();
        },
        onError: (Object error) =>
            debugPrint('Could not load saved sales: $error'),
      );
    }
    notifyListeners();
  }

  /// Saves the sale, or unsaves it if it's already saved. Returns whether
  /// it's saved now. The button changes at once; a failed write puts it back
  /// and rethrows.
  Future<bool> toggle(String saleId) async {
    final uid = _uid;
    if (uid == null) throw StateError('No signed-in Firebase user.');
    final save = !isSaved(saleId);
    _pending[saleId] = save;
    notifyListeners();
    try {
      if (save) {
        await store.save(uid, saleId);
        _savedIds.add(saleId);
      } else {
        await store.remove(uid, saleId);
        _savedIds.remove(saleId);
      }
      return save;
    } finally {
      if (_uid == uid) _pending.remove(saleId);
      notifyListeners();
    }
  }

  /// True only the first time a guest ever saves a sale on this device, when
  /// it's worth offering an account that keeps saves on any device.
  bool takeGuestNudge() {
    if (!_isGuest || guestNudgeShown) return false;
    guestNudgeShown = true;
    onGuestNudgeShown?.call();
    return true;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}

/// Saves or unsaves a sale and says so in a small pill. Tapping Save
/// again undoes it. The first time a guest ever saves, a dialog offers an
/// account instead; the sale is saved either way, and signing in keeps it.
Future<void> toggleSavedSale(
  BuildContext context,
  String saleId, {
  SavedSales? savedSales,
}) async {
  final controller = savedSales ?? SavedSales.instance;
  final messenger = ScaffoldMessenger.of(context);
  final saving = !controller.isSaved(saleId);
  final nudge = saving && controller.takeGuestNudge();
  final result = controller.toggle(saleId);
  messenger.hideCurrentSnackBar();
  if (nudge) {
    unawaited(_offerAccountForSaves(context));
  } else {
    messenger.showSnackBar(
      SnackBar(
        // A pill just wide enough for its words, floating above the tab bar.
        behavior: SnackBarBehavior.floating,
        width: saving ? 200 : 210,
        shape: const StadiumBorder(),
        duration: const Duration(seconds: 2),
        content: Text(
          saving ? 'Saved to My sales' : 'Removed from saved',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
  try {
    await result;
  } catch (error) {
    debugPrint('Could not update saved sale $saleId: $error');
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          width: 340,
          shape: StadiumBorder(),
          content: Text('Couldn’t update your saved sales. Try again.'),
        ),
      );
  }
}

/// Asks a guest, once, whether to sign in so saves follow them. The sale is
/// already saved; signing in carries it to the account ([SavedSales.follow]).
Future<void> _offerAccountForSaves(BuildContext context) async {
  final signIn = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => Dialog(
      key: const Key('save-account-offer'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 300),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(
                Icons.bookmark_sharp,
                size: 36,
                color: Theme.of(dialogContext).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              const Text(
                'Sign in to keep your saved sales on all your devices.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 17, height: 1.35),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Sign in'),
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('No thanks'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (signIn == true && context.mounted) await openAccountSignIn(context);
}

/// The Save button on a sale's page: a round bookmark next to Get
/// directions, filled once saved. [labeled] adds the word Save (or Saved)
/// for when it stands alone, without a directions button beside it.
class SaveSaleButton extends StatelessWidget {
  const SaveSaleButton({
    super.key,
    required this.saleId,
    this.labeled = false,
    this.savedSales,
  });

  final String saleId;
  final bool labeled;
  final SavedSales? savedSales;

  @override
  Widget build(BuildContext context) {
    final controller = savedSales ?? SavedSales.instance;
    final colors = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final saved = controller.isSaved(saleId);
        void toggle() =>
            toggleSavedSale(context, saleId, savedSales: controller);
        final icon = Icon(
          saved ? Icons.bookmark_sharp : Icons.bookmark_border_sharp,
        );
        return Semantics(
          button: true,
          toggled: saved,
          label: 'Save sale',
          excludeSemantics: true,
          onTap: toggle,
          child: labeled
              ? OutlinedButton.icon(
                  key: Key('save-sale-$saleId'),
                  onPressed: toggle,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  icon: icon,
                  label: Text(saved ? 'Saved' : 'Save'),
                )
              : IconButton.outlined(
                  key: Key('save-sale-$saleId'),
                  tooltip: saved ? 'Remove from saved' : 'Save sale',
                  onPressed: toggle,
                  iconSize: 24,
                  style: IconButton.styleFrom(
                    fixedSize: const Size.square(52),
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.outline),
                  ),
                  icon: icon,
                ),
        );
      },
    );
  }
}
