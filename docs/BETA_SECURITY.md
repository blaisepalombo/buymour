# BuyMour beta security and moderation

## API keys

- Use a separate Google Maps key for each platform.
- Restrict the Android key to the Android app `com.buymour.app` and the
  signing certificate SHA-1 used by the beta build. Restrict its API access to
  Maps SDK for Android and Places API (New).
- Restrict the iOS key to the iOS bundle identifier `com.buymour.app`.
  Restrict its API access to Maps SDK for iOS and Places API (New).
- Each platform's Maps key is also its address-suggestion key (the beta builds
  pass it as `BUYMOUR_PLACES_API_KEY`). Without Places API (New), the posting
  form shows "Address suggestions are unavailable" (#59).
- The restricted Cloud Console key is named `BuyMour iOS`. Use **Show key**
  when preparing a Mac build; do not copy the value into a tracked file.
- Never commit either mobile key. Android reads
  `BUYMOUR_ANDROID_MAPS_API_KEY` from the build environment. iOS reads
  `BUYMOUR_IOS_MAPS_API_KEY` from the ignored
  `ios/Flutter/Secrets.xcconfig` file.

## Removing an abusive listing during the private beta

1. Record the listing ID and owner ID from the `sales` document in the
   Firebase console.
2. Delete the listing document from Firestore immediately so it disappears
   from the app.
3. Delete the matching Storage folder at
   `salePhotos/{ownerId}/{saleId}` so the listing's photos are removed too.
4. Record the reason, listing ID, owner ID, and removal time in the beta test
   log. Contact the tester directly and remove them from the beta if needed.

Firebase console access is limited to the project owner. App users can delete
only their own listings; the deployed rules reject client-side removal of
another user's listing.

## Firebase App Check decision

App Check will be registered and observed on the physical beta builds, but
enforcement will remain off for the first five-tester pilot. This avoids
locking out testers while the Android Play Integrity and Apple DeviceCheck
registrations are verified. Before distribution expands beyond the private
pilot:

1. Register Android with Play Integrity and iOS with DeviceCheck in the
   Firebase console.
2. Exercise authentication, Firestore, and Storage on real beta builds and
   confirm valid App Check metrics.
3. Enable enforcement for Firestore and Storage only after both platforms are
   producing valid tokens.

## Repeatable security test

Run `npm run test:rules`. The command starts an isolated Firestore emulator,
runs allowed and rejected write cases, and then shuts the emulator down. It
never connects to the production database. The current Firestore emulator
requires Java 21 or newer; the Java runtime bundled with current Android Studio
can be used.

## iPhone setup and test

1. On the Mac used for the iPhone build, copy
   `ios/Flutter/Secrets.xcconfig.example` to
   `ios/Flutter/Secrets.xcconfig`.
2. Put the iOS-restricted Maps key after `BUYMOUR_IOS_MAPS_API_KEY =`.
3. Connect the iPhone, trust the Mac if prompted, select it in Xcode, and run
   the Runner target.
4. Confirm the map renders and can select a sale location.
5. Choose a photo from the library, then use **Take a photo** and accept the
   iOS prompts.
6. Post, edit, end, and delete a test listing. Confirm the changes appear on a
   second device or browser.
