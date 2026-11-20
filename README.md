# BuyMour

BuyMour puts local garage, yard, estate, and moving sales on one map, so
shoppers can plan a Saturday and hosts can post a sale in a few minutes.
It's a Flutter app (Android, iPhone, and web at
[app.buymour.com](https://app.buymour.com)) on Firebase.

## What it does

**Shoppers**
- Browse upcoming sales on a list, a grid, or the Map tab, filtered by date,
  distance, sale type, tags, and when they were posted.
- Each sale page has the dates and hours, the address, tags, photos (or item
  drawings), a small map that opens a pop-up map, and **Get directions** and a
  bookmark **Save** pinned at the bottom.
- Saved sales collect in **My sales > Saved**.
- Sales from city garage sale permits (McKinney, Arlington, Cleburne and
  Pearland, TX, and Oklahoma City, OK) are imported
  nightly, so the map has real sales before anyone posts.

**Hosts**
- **Quick post:** describe the sale in a sentence (or paste a post you wrote)
  and add a few photos; Claude fills in the form to review before posting.
  Up to 10 a day per account.
- Or post a sale in five steps: photos, details and tags, address, dates and
  hours, review.
- The address or hours can be added later ("I'll add this later"); shoppers
  see "coming soon" until the host edits the sale.
- Edit, end, or delete your own sales. Shoppers can report a sale.

## Project layout

| Path | What's there |
| --- | --- |
| `lib/main.dart` | Most of the app: data models, Sales, Map, sale page, posting form |
| `lib/quick_post.dart` | Quick post: the host's words and photos become a draft (Claude) |
| `lib/saved_sales.dart` | Saved sales and the Save button |
| `lib/accounts.dart` | Sign-in (Google, Apple, email) and profiles |
| `functions/` | Cloud Functions (below) |
| `firestore.rules`, `storage.rules` | Security rules |
| `landing/` | buymour.com landing, privacy, and terms pages |
| `tool/` | Release scripts and the city permit dry run |
| `docs/` | Release, security, launch, and measurement notes |

### Cloud Functions

| Function | What it does |
| --- | --- |
| `importCityPermits` | Nightly (4 AM Central) import of city garage sale permits |
| `deleteOrphanPhotos` | Daily cleanup of sale photos no sale uses |
| `emailOnSaleReport` | Emails the team when a shopper reports a sale (uses `RESEND_API_KEY`) |
| `draftSaleFromPost` | Quick post: Claude Sonnet turns a host's description into a draft (uses `ANTHROPIC_API_KEY`; verified accounts only, 10 a day each) |

Secrets live in Firebase Secret Manager and are never in the repository.
Set one with `firebase functions:secrets:set NAME --project buymour`.

## Run it locally

```powershell
flutter pub get
flutter run -d web-server --web-port 8765 --web-hostname localhost
```

Then open http://localhost:8765. An Android emulator works too:
`flutter run -d emulator-5554`.

A local web run has no App Check token. Quick post always needs one, and once
App Check is enforced on Firestore and Storage, so does loading sales; use demo
mode (below) for local work, or register a debug token in **Firebase > App
Check**.

### Demo mode (no live project needed)

Runs against local emulators with sample sales, so nothing touches
production:

```powershell
npx firebase-tools emulators:start --only firestore,auth --project buymour
node tool/seed-demo-sales.mjs     # in a second terminal
flutter run -d web-server --web-port 8765 --dart-define=BUYMOUR_USE_EMULATORS=true
```

The sample photos are served from production Storage, so they only load while
the live project is up.

## Maps keys

Each platform has its own restricted Google Maps key, which is also its
address-search (Places API (New)) key:

| Platform | Where the key goes | Committed? |
| --- | --- | --- |
| Web | `web/index.html` (the Maps script tag) | Yes; it's public and restricted to the BuyMour sites |
| Android | `BUYMOUR_ANDROID_MAPS_API_KEY` environment variable at build time | No |
| iPhone | `BUYMOUR_IOS_MAPS_API_KEY` in `ios/Flutter/Secrets.xcconfig` (copy `Secrets.xcconfig.example`) | No, Git ignores it |

Restrictions and APIs per key: [`docs/BETA_SECURITY.md`](docs/BETA_SECURITY.md).

## Set it up on your own Firebase project

The repo points at the Firebase project `buymour`. Taking over that project
needs no code change ([`docs/HANDOFF.md`](docs/HANDOFF.md)). To run BuyMour on a
new project instead:

1. Create the project, upgrade it to the Blaze plan, and turn on Firestore,
   Storage, Authentication (Google, Apple, email) and App Check.
2. `dart pub global activate flutterfire_cli`, then `flutterfire configure`.
   It rewrites `lib/firebase_options.dart`,
   `android/app/google-services.json` and the `flutter` block of
   `firebase.json`.
3. Replace `buymour` with the new project ID in `tool/deploy_web_app.ps1` and
   `tool/seed-demo-sales.mjs`, and the Hosting site names (`buymour`,
   `buymour-app`) in `firebase.json`.
4. Deploy the rules and functions:
   `firebase deploy --only firestore:rules,storage,functions --project NEW_ID`.
5. Set the server secrets (`RESEND_API_KEY`, `ANTHROPIC_API_KEY`) with
   `firebase functions:secrets:set NAME --project NEW_ID`.
6. Create the three Maps keys (above) and the web reCAPTCHA key for App Check
   (`BUYMOUR_RECAPTCHA_SITE_KEY`, see `tool/deploy_web_app.ps1`).

## Tests

```powershell
flutter analyze
flutter test                       # app tests
cd functions; npm test; cd ..      # Cloud Functions tests
npm run test:rules                 # Firestore rules in the emulator
```

The rules tests need Java 21 or newer. Android Studio's bundled Java works:
set `JAVA_HOME` to `C:\Program Files\Android\Android Studio\jbr` first.

## Releasing

- **Web app:** `.\tool\deploy_web_app.ps1` builds and deploys app.buymour.com.
- **Landing site (buymour.com):** plain HTML in `landing/`, deployed with
  `npx --yes firebase-tools@15.32.1 deploy --only hosting:buymour --project buymour`.
- **Android beta:** Codemagic's **Android beta** workflow from `main` builds,
  signs, and sends it to Firebase App Distribution with the notes in
  `tool/android_beta_notes.txt`. The backup is `.\tool\build_android_beta.ps1`
  on a computer with the Android SDK (details in docs/BETA_BUILD.md).
- **iPhone beta:** Codemagic's **iPhone TestFlight beta** workflow from `main`,
  then add the build to the TestFlight groups.
- **App Store:** BuyMour has only shipped to TestFlight so far. To release,
  pick a TestFlight build in App Store Connect, fill in the store listing and
  privacy details, and submit it for review.
- **Google Play:** not set up yet. Create a Play developer account and app
  `com.buymour.app`, then upload the signed bundle from
  `flutter build appbundle --release` (signing setup in
  [`docs/BETA_BUILD.md`](docs/BETA_BUILD.md)).
- **Functions and rules:** `firebase deploy --only functions:NAME` or
  `--only firestore:rules`, with `--project buymour`. Deploy rules before an
  app version that writes new fields.

Details: [`docs/HANDOFF.md`](docs/HANDOFF.md) (taking over BuyMour),
[`docs/BETA_BUILD.md`](docs/BETA_BUILD.md) (builds and signing),
[`docs/BETA_SECURITY.md`](docs/BETA_SECURITY.md) (keys and moderation),
[`docs/LAUNCH_OUTREACH.md`](docs/LAUNCH_OUTREACH.md) (launch notes), and
[`docs/PILOT_MEASUREMENT.md`](docs/PILOT_MEASUREMENT.md) (analytics).
