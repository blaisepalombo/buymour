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
another user's listing. To stop someone from posting again, disable their user
in **Authentication > Users**.

## Accounts and posting rules

Shoppers browse with a silent anonymous sign-in. Posting, editing, and photo
uploads need a real account (Apple, Google, or email and password) with a
verified email and a public display name (#78).

- Creating an account links it to the visitor's anonymous user, so the user ID
  stays the same and anything made before signing in stays theirs.
- `users/{uid}` holds the private profile: `displayName` plus the posting
  stamp (`lastPostAt`, `lastSaleId`, `windowStart`, `postsInWindow`). Only the
  owner can read or write it.
- Every new sale is written in a batch with the posting stamp. The rules allow
  **one new sale a minute and ten per 24 hours** per account, and require the
  sale's `organizerName` to match the profile.
- Storage uploads require a verified account.
- Sales posted anonymously during the pilot remain editable and deletable by
  their original owner.
- Settings > Account offers sign-out and account deletion. Deleting removes the
  profile, every sale the account posted, its photos, and the sign-in record.

### Console setup (owner)

1. **Authentication > Sign-in method:** enable **Email/Password**, **Google**,
   and **Apple**.
2. **Google on Android:** add the debug, upload (`buymour-upload`), and Play
   app-signing SHA-1 fingerprints to the Android app in Project settings, then
   download the new `google-services.json` into `android/app/`.
3. **Google on iOS:** download the new `GoogleService-Info.plist`, copy its
   `CLIENT_ID` into `iosClientId` in `lib/firebase_options.dart` (or run
   `flutterfire configure`), and add its `REVERSED_CLIENT_ID` as a URL scheme
   in `ios/Runner/Info.plist`.
4. **Apple on iPhone:** turn on the **Sign in with Apple** capability for
   `com.buymour.app` in the Apple Developer portal and Xcode, then regenerate
   the provisioning profile used by the TestFlight workflow.
5. **Apple on Android and web:** create a Services ID and a Sign in with Apple
   key in the Apple Developer portal and enter them in the Firebase Apple
   provider. Add the Firebase handler URL as a return URL.
6. **Authorized domains:** add `buymour.com` and `app.buymour.com` (#82).

## Firebase App Check

The app activates App Check on startup:

| Platform | Provider | Notes |
| --- | --- | --- |
| iPhone | App Attest, falling back to DeviceCheck | Works for TestFlight and App Store builds |
| Android | Play Integrity, or reCAPTCHA when built with `BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY` | Play Integrity only recognizes installs from Google Play, so App Distribution builds need the reCAPTCHA key |
| Web | reCAPTCHA Enterprise from `BUYMOUR_RECAPTCHA_SITE_KEY` | Skipped when the key isn't set |
| Debug builds | Debug provider | Register the printed debug token in the console |

Enforcement stays **off** until every build people actually use sends valid
tokens. Turning it on earlier would lock out older builds.

1. Register each app in **App Check** (App Attest/DeviceCheck for iOS, Play
   Integrity and/or reCAPTCHA for Android, reCAPTCHA Enterprise for web).
2. Ship builds with App Check, then watch **App Check > APIs** until nearly
   all Firestore and Storage requests are verified.
3. Enforce Firestore and Storage. Old builds without App Check stop working at
   that point, so ask testers to update first.

## Cost safety net

- Set a Google Cloud **budget** with email alerts at 50%, 90%, and 100%.
- Set per-day **quotas** on Places API (New) and the Maps SDKs in
  APIs & Services > Quotas so a script can't run up the bill.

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
