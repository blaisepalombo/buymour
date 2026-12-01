# BuyMour handoff

Everything a new owner takes over, and how to move each piece. This file holds
no secrets: keys, passwords and signing files are handed over separately
(see [Handing over secrets](#handing-over-secrets)).

## What BuyMour is made of

| Piece | Where it lives | Moves by |
| --- | --- | --- |
| Code | GitHub `blaisepalombo/buymour` (private) | Repo transfer, or a fresh repo (#157) |
| Landing page | buymour.com, Firebase Hosting site `buymour` (`landing/`) | Moves with the Firebase project |
| Web app | app.buymour.com, Firebase Hosting site `buymour-app` | Moves with the Firebase project |
| Domain | buymour.com, registered and DNS on Cloudflare | Transfer out to the buyer's registrar |
| Backend | Firebase / Google Cloud project `buymour`: Firestore, Storage, Auth, Functions, Hosting, App Check, Analytics | Add the buyer as Owner |
| Map and address search | Three Google Maps keys in project `buymour` (web, Android, iPhone) | Move with the project |
| Server secrets | Secret Manager: `RESEND_API_KEY`, `ANTHROPIC_API_KEY` | Buyer sets their own |
| iPhone app | App Store Connect, bundle ID `com.buymour.app`, Apple ID `6821060329`, TestFlight only | See [iPhone app](#iphone-app) |
| Android app | Package `com.buymour.app`, Firebase App Distribution (no Google Play listing) | Moves with the Firebase project, plus the upload key |
| Phone builds | Codemagic (`codemagic.yaml`): iPhone and Android betas; GitHub Actions `testflight.yml` for iPhone too | Buyer adds their own Apple signing, upload keystore, and Firebase service account |
| Email | Resend (sends report emails and beta@buymour.com) | Buyer's own Resend account |
| Brand accounts | BuyMour Gmail, Search Console, Facebook Page, Meta business portfolio and ad account | Hand over logins, or add the buyer as admin |

## Order of transfer

1. **Before signing:** the buyer gets read access to the repo, this doc, the
   demo recording, and a live or local demo (demo mode, below).
2. **At closing (escrow):**
   1. Repo
   2. Firebase / Google Cloud project, with billing switched to the buyer's account
   3. Domain
   4. iPhone app and Android upload key
   5. Brand accounts
3. **After:** the buyer sets new server secrets and Maps key restrictions, then
   the seller is removed from every account.

## Code (GitHub)

- **Transfer:** GitHub > Settings > General > Transfer ownership, to the
  buyer's account. Issues, the project board and Actions history go with it.
- **Or a fresh repo:** hand over a copy with one squashed commit, so the
  history carries no personal info (#157). Steps:
  1. `git archive main` into an empty folder, then `git init` and one commit
     authored as BuyMour.
  2. Point the repo name in `AGENTS.md`, `docs/BETA_BUILD.md` and this file at
     the new repo.
  3. Re-scan: `git grep -i -E "<owner name>|<owner handle>|@gmail.com"` should
     only find `buymour@gmail.com`.
  4. Push to the new repo under the `buymour` account and give the buyer read
     access.
- Left for the buyer to change: the Apple team ID in
  `ios/Runner.xcodeproj` (their own team) and the governing-law line in
  `landing/terms.html` (currently Idaho).
- GitHub Actions secrets (the TestFlight workflow) don't transfer in a way the
  buyer can read. The buyer adds their own (list in docs/BETA_BUILD.md).

## Firebase and Google Cloud project `buymour`

Everything server-side is in this one project: the database, photos, sign-in,
the four Cloud Functions, both Hosting sites, App Check and the Maps keys.

1. Google Cloud console > IAM: add the buyer's Google account as **Owner**.
2. The buyer links **their own billing account** (Billing > Manage billing
   accounts > Change billing). The current owner's free trial ends
   Dec 22, 2026 (#141).
3. The buyer checks the budget alert ($10/month, alerts at 50/90/100%) and the
   daily quotas on Places API (New) and the Maps SDKs. Budgets only warn;
   quotas are the hard stop.
4. The current owner removes themselves from IAM and from Firebase project
   settings > Users and permissions.
5. Firebase project settings: change the **support email** shown on sign-in and
   App Distribution invite pages to the buyer's address.

### If billing lapsed

If the free trial ended before the sale, the hosted app (Functions, photos,
maps) may be partly down. Nothing is deleted. Linking a billing account brings
it back; expected cost at current traffic is near $0/month. To check the app
without the live project, use demo mode:

```powershell
npx firebase-tools emulators:start --only firestore,auth --project buymour
node tool/seed-demo-sales.mjs     # in a second terminal
flutter run -d web-server --web-port 8765 --dart-define=BUYMOUR_USE_EMULATORS=true
```

The demo sales' photos are still served from production Storage, so they may
not load while billing is off.

## Domain (buymour.com)

- Registered with Cloudflare Registrar; DNS is on Cloudflare too.
- DNS records to keep: Firebase Hosting for buymour.com and app.buymour.com,
  the Search Console TXT record, and Resend's sending records. Export them
  first (DNS > Records > Export) so the buyer can recreate them.
- **Moving it:** Cloudflare Registrar may not move a domain straight to
  another Cloudflare account; check Cloudflare's current docs. The usual path
  is a transfer out: unlock the domain, get the auth code, and the buyer
  starts the transfer at their registrar. Transfers out are blocked for 60
  days after a domain is registered or transferred in: buymour.com was
  registered Oct 7, 2026, so that lock ends around Dec 6, 2026. Cloudflare's
  **Move to another account** hands it to a buyer's Cloudflare account instead.
- Cloudflare redacts WHOIS by default; the buyer should keep privacy on at
  their registrar.

## Maps keys

| Key | Restricted to | Lives in |
| --- | --- | --- |
| Web | Websites buymour.com, app.buymour.com, buymour-app.web.app | `web/index.html` (public by design) |
| Android | App `com.buymour.app` + upload certificate SHA-1 | `BUYMOUR_ANDROID_MAPS_API_KEY` at build time |
| iPhone (`BuyMour iOS`) | Bundle ID `com.buymour.app` | `ios/Flutter/Secrets.xcconfig` (not in Git) |

The keys move with the project. If the Android signing key changes, add the new
SHA-1 to the Android key's restrictions. Details: docs/BETA_SECURITY.md.

## Server secrets

| Secret | Used by | Buyer does |
| --- | --- | --- |
| `RESEND_API_KEY` | `emailOnSaleReport` (emails when a sale is reported) | Creates a Resend account, verifies buymour.com, sets the key |
| `ANTHROPIC_API_KEY` | `draftSaleFromPost` (Quick post for hosts) | Creates a Claude API key with a monthly spend limit, sets it |

Set each with `firebase functions:secrets:set NAME --project buymour`, then
redeploy that function. The current owner then revokes their old keys.

Quick post answers any verified account, 10 times a day each (counted in
`quickPostUsage`; change `dailyQuickPostLimit` in
`functions/sale-from-post.js`). Each call costs about a cent or less of
Claude usage.

## iPhone app

- The app is in App Store Connect under the current owner's **individual**
  developer account, with TestFlight builds only. Build 23
  is the newest; TestFlight builds expire after 90 days.
- **The app can't be transferred through Apple as-is:** App Transfer needs a
  version released on the App Store, and BuyMour has only been on TestFlight
  (checked Nov 20, 2026). The buyer creates a new app record under their own
  developer account, which needs a new bundle ID. Then update `ios/Runner.xcodeproj`, `firebase_options.dart`
  (via `flutterfire configure`) and the iPhone Maps key restriction.
- Sign in with Apple is configured under the current owner's Apple team. On a
  new team the buyer sets it up again: Apple developer portal (Sign in with
  Apple capability and key), then Firebase > Authentication > Apple.
- App Attest (App Check) is tied to the Apple team too: register the new team
  in Firebase App Check.
- Builds: the buyer adds their own App Store Connect API key, distribution
  certificate and provisioning profile to GitHub Actions or Codemagic
  (docs/BETA_BUILD.md).

## Android app

- Distributed only through Firebase App Distribution (group
  `buymour-beta-testers`). It moves with the Firebase project.
- **Upload keystore:** hand over the `.jks` file and its passwords securely.
  Without it the buyer can still build with a new key, since there's no Play
  listing yet, but testers would need to uninstall first.
- Google Play: never set up. The buyer would create a Play developer account
  and listing.

## Sign-in

Google, Apple and email sign-in, all in Firebase Authentication. Google sign-in
moves with the project. Apple needs the steps above. Check **Authorized
domains** still lists buymour.com, app.buymour.com and buymour-app.web.app.

## Brand accounts

Hand over logins, or add the buyer as admin and then remove yourself:

- **BuyMour Gmail:** owns Search Console for buymour.com and sends as
  beta@buymour.com through Resend. Mail to beta@ currently forwards to the
  owner's personal inbox: change the forward to the buyer.
- **Google Search Console:** buymour.com domain property.
- **Facebook Page "BuyMour"**, the Meta business portfolio, and the ad account
  "BuyMour Ads": add the buyer as admin; remove the owner's card from the ad
  account.

## Handing over secrets

Never through GitHub, email or chat. Use a password manager share or a
one-time secret link, at closing:

- Android upload keystore (`.jks`) and its passwords
- Logins for the brand accounts that can't add a second admin
- Anything else the buyer can't recreate (most keys they should create fresh)

## Running costs (Nov 2026)

Near $0/month at current traffic, inside Firebase and Maps free usage. The
paid risks are Maps and Places requests at volume; the daily quotas cap them.
Claude API (Quick post) and Resend are pay-per-use or free tier.

## Adding a city

The nightly import reads public garage sale permits. To add a city, add it to
`cities` in `functions/city-permits.js` with a `toPermit` mapper and a test in
`functions/city-permits.test.js`, check with `node tool/import-city-permits.mjs`,
then deploy the function. Candidates and notes are on #128.

## Known items

Status on Dec 1, 2026 (Flutter 3.44.2):

- **App health:** `flutter analyze` reports no issues; all 238 app tests and
  27 Cloud Functions tests pass, plus 34 security-rule tests.
- **Flutter packages:** 72 have newer versions. The Firebase packages are one
  major version behind (for example `firebase_core` 4 → 5, `cloud_firestore`
  6 → 7, `firebase_auth` 6 → 7). Upgrade them together in one change: each
  pins an exact iPhone Firebase SDK, and mixing versions breaks the iPhone
  build (docs/BETA_BUILD.md). Run `flutter pub outdated` for the full list.
- **Cloud Functions:** direct dependencies are current. `npm audit` shows 6
  moderate warnings, all inside `firebase-admin`'s own dependencies
  (`google-gax` → `rimraf` → `glob` → `minimatch`, and `gaxios`). They clear
  when `firebase-admin` ships an update; BuyMour's own code doesn't use those
  packages.
- **Security:** App Check is set up but not enforced yet (#85).
- **iPhone SDK:** from April 2027 Apple requires builds made with the iOS 27
  SDK (Xcode 27). Codemagic uses `xcode: latest`, so builds pick it up once
  Xcode 27 ships; check the first build after that.
- Open ideas, not built: onboarding (#51), back to top (#52), route planning
  (#125), more cities (#128), public beta links (#92), short-form video (#150).
