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
- Sales from city garage sale permits (McKinney and Arlington, TX) are imported
  nightly, so the map has real sales before anyone posts.

**Hosts**
- Post a sale in five steps: photos, details and tags, address, dates and
  hours, review.
- The address or hours can be added later ("I'll add this later"); shoppers
  see "coming soon" until the host edits the sale.
- Edit, end, or delete your own sales. Shoppers can report a sale.

**Admin**
- On a phone, the BuyMour import accounts can open a Facebook (or other) post
  in a built-in browser and tap **Import this post**: Claude turns it into a
  draft to review before posting.

## Project layout

| Path | What's there |
| --- | --- |
| `lib/main.dart` | Most of the app: data models, Sales, Map, sale page, posting form |
| `lib/post_import.dart` | Admin post import (built-in browser, Claude draft) |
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
| `draftSaleFromPost` | Admin post import: Claude Sonnet turns a post into a draft (uses `ANTHROPIC_API_KEY`; only the emails in `IMPORT_ADMIN_EMAILS` may call it) |

Secrets live in Firebase Secret Manager and are never in the repository.
Set one with `firebase functions:secrets:set NAME --project buymour`.

## Run it locally

```powershell
flutter pub get
flutter run -d web-server --web-port 8765 --web-hostname localhost
```

Then open http://localhost:8765. An Android emulator works too:
`flutter run -d emulator-5554`.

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

- **Web:** `.\tool\deploy_web_app.ps1` builds and deploys app.buymour.com.
- **Android beta:** `.\tool\build_android_beta.ps1` bumps the build number,
  shows the tester notes from `tool/android_beta_notes.txt` (press Enter or
  type new ones), builds, signs, and uploads to Firebase App Distribution.
  Commit `pubspec.yaml` and the notes afterward.
- **iPhone beta:** Codemagic's **iPhone TestFlight beta** workflow from `main`,
  then add the build to the TestFlight groups.
- **Functions and rules:** `firebase deploy --only functions:NAME` or
  `--only firestore:rules`, with `--project buymour`. Deploy rules before an
  app version that writes new fields.

Details: [`docs/BETA_BUILD.md`](docs/BETA_BUILD.md) (builds and signing),
[`docs/BETA_SECURITY.md`](docs/BETA_SECURITY.md) (keys and moderation),
[`docs/LAUNCH_OUTREACH.md`](docs/LAUNCH_OUTREACH.md) (launch notes), and
[`docs/PILOT_MEASUREMENT.md`](docs/PILOT_MEASUREMENT.md) (analytics).
