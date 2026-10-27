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

## Reports and hiding listings

Shoppers tap **Report this sale** on a sale page and pick a reason (spam or
scam, offensive, wrong details, sale is over, other) with an optional note.
Reports land in the private `reports` collection, one per person per sale (the
document ID is `{saleId}_{reporterUid}`). Only the console can read them.

Each new report also triggers the Cloud Function `emailOnSaleReport`
(`functions/index.js`), which emails **beta@buymour.com** from
`reports@buymour.com` through Resend. The email has the reason, note, sale
title, address, organizer name, how many reports the sale has, and links to
the sale and report in the console. The Resend API key is the Firebase secret
`RESEND_API_KEY` (`firebase functions:secrets:set RESEND_API_KEY`); buymour.com's
Resend DNS records (DKIM, the `send`/`rsend` CNAMEs, and DMARC) are in
Cloudflare. If an email fails, the error appears in **Functions > Logs**, and
the report itself is still saved. Deploy changes with
`firebase deploy --only functions` and test the email builder with
`npm test` in `functions/`.

To handle a report:

1. Open the reported sale in **Firestore > sales > {saleId}**.
2. To **hide** it, add a field `hidden` (boolean) set to `true`. The sale
   disappears for shoppers right away. The owner still sees it in My sales,
   marked **Hidden**, and the rules stop owners from clearing the flag.
3. To **remove** it entirely, delete the sale document and its Storage folder
   at `salePhotos/{ownerId}/{saleId}`.
4. For repeat or serious problems, disable the owner in **Authentication >
   Users**. Then they can't sign in to post again.
5. Delete or archive the handled report documents.

Firebase console access is limited to the project owner. App users can delete
only their own listings; the deployed rules reject client-side removal of
another user's listing. The community rules shown in the app live in
`lib/reports.dart`.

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
| iPhone | App Attest, falling back to DeviceCheck | Works for TestFlight and App Store builds. Needs the App Attest capability on `com.buymour.app` and the `appattest-environment` entitlement (`production`) in `ios/Runner/Runner.entitlements` |
| Android | Play Integrity, or reCAPTCHA when built with `BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY` | Play Integrity only recognizes installs from Google Play, so App Distribution builds need the reCAPTCHA key |
| Web | reCAPTCHA Enterprise with the **BuyMour Web** key (`tool/deploy_web_app.ps1`) | The key accepts buymour.com and app.buymour.com only |
| Debug builds | Debug provider | Register the printed debug token in the console |

Enforcement stays **off** until every build people actually use sends valid
tokens. Turning it on earlier would lock out older builds.

`tool/build_android_beta.ps1` passes the Android reCAPTCHA site key to the
build (override it with `BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY`). The site key
isn't secret. It's the **BuyMour Android** key in **Google Cloud > Security >
Fraud Defense > Keys**: an Android key for `com.buymour.app` that allows
installs from outside Google Play. It's also registered for the Android app
in **Firebase > App Check**. The web key works the same way through
`tool/deploy_web_app.ps1`.

1. Register each app in **App Check** (App Attest/DeviceCheck for iOS, Play
   Integrity and/or reCAPTCHA for Android, reCAPTCHA Enterprise for web).
2. Ship builds with App Check, then watch **App Check > APIs** until nearly
   all Firestore and Storage requests are verified.
3. Enforce Firestore and Storage. Old builds without App Check stop working at
   that point, so ask testers to update first.

## Orphaned photos

The scheduled Cloud Function `deleteOrphanPhotos` (`functions/index.js`) runs
every day at 3:00 a.m. Mountain time. It deletes sale photos more than a day
old that no sale uses: uploads abandoned before a sale was saved, photos left
behind by a failed edit, photos of deleted sales, and files a script uploaded
without posting. The logic is in `functions/photo-cleanup.js` and is tested
with `npm test` in `functions/`. Each run logs how many files it checked and
deleted in **Functions > Logs**.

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
