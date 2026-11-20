# Notes for coding agents

Read this before working on BuyMour. The [README](README.md) covers what the
app does, the layout, tests, and releasing; this file adds how to work here.

## The project

BuyMour is a garage sale map: Flutter (Android, iPhone, web at
app.buymour.com) on Firebase (Firestore, Storage, Auth, Functions, Hosting).
Most app code is in `lib/main.dart`. GitHub repo: `blaisepalombo/buymour`.
Plans and status live on the **BuyMour Beta Readiness** project board
(GitHub project 1) and its issues; check the board before starting.

## Working rules (from the owner)

- **Branch and PR for every change.** Never commit straight to `main`.
- **Ask before merging, pushing to `main`, or deploying** (web, functions,
  rules) unless the owner says go for that change.
- **No new features unless asked.** Fix what's asked; suggest the rest.
- **Accessibility matters:** semantic labels, 48px+ tap targets, large text
  that wraps instead of shrinking or overflowing, reduced motion respected.
- **Show visual changes before building them** when they're a judgment call
  (a mockup or a local preview), and let the owner check locally before a PR.
- **Keep the owner anonymous.** Public surfaces say BuyMour, never a personal
  name or email (issue #81). Outreach uses BuyMour accounts only. Don't put
  personal emails in app code (it ships to the public): the post import checks
  SHA-256 fingerprints in `lib/post_import.dart`.
- **Plain, short writing** in UI text, PRs, and issue comments.

## Secrets and safety

- Never ask for, read, paste, or store secrets: API keys, signing keys and
  passwords, `.p8`/`.p12`/`.jks` files, or the owner's key notes. The owner
  types secrets into terminal prompts or Firebase Secret Manager themselves.
- Server secrets live in Secret Manager: `RESEND_API_KEY`,
  `ANTHROPIC_API_KEY`, `IMPORT_ADMIN_EMAILS` (comma-separated import accounts). Set with
  `firebase functions:secrets:set NAME --project buymour`.
- Don't post, email, or message anyone on the owner's behalf without an
  explicit yes for that message. Don't scrape sites that block scripts.

## Commands

```powershell
flutter analyze
flutter test
cd functions; npm test; cd ..
npm run test:rules        # needs Java 21: JAVA_HOME = Android Studio's jbr
flutter run -d web-server --web-port 8765 --web-hostname localhost
```

Deploys always pass `--project buymour` (there's no default project):
`firebase deploy --only functions:NAME` or `--only firestore:rules`.
Web: `powershell -ExecutionPolicy Bypass -File tool/deploy_web_app.ps1`
(run it in its own process; in some shells Flutter's "Wasm dry run" notice
stops the script). Verify a web deploy by comparing the md5 of the live
`main.dart.js` with `build/web/main.dart.js`.

## Gotchas

- Builds rewrite `macos/Flutter/GeneratedPluginRegistrant.swift`. Revert it
  (`git checkout -- macos/`) before committing.
- The Android beta script bumps `pubspec.yaml` and may edit
  `tool/android_beta_notes.txt`. Commit both after a successful upload.
- **Firebase iOS SDK pins:** every FlutterFire package pins an exact Apple
  SDK version; mixing versions breaks the iPhone build. Bump them together
  (see docs/BETA_BUILD.md).
- **Deploy Firestore rules before** any app version that writes new sale
  fields, or posting fails.
- Widget tests run in an 800x600 window. The sale page has a pinned bottom
  bar and a map, so tests may need `ensureVisible` or `scrollUntilVisible`,
  and `find.byType(GoogleMap)` can match two maps.
- Google Maps on web is an HTML element: Flutter buttons drawn over it need
  `PointerInterceptor`.
- The Claude post import function (`functions/sale-from-post.js`) uses
  `claude-sonnet-5-5` with structured JSON output. Change the model only if
  the owner asks.

## Where things stand (Nov 17, 2026)

- Latest beta: 1.0.0 (11) on Android; iPhone build 23 (needs adding to the
  TestFlight groups). Phone checks are on issue #76.
- The DFW soft launch (#84) proved supply, not reach. Next is short-form
  video and native posts (#150).
- Before Dec 22: upgrade Firebase billing (#141, owner adds the card).
- Next code items on the board: back-to-top on Sales (#52), route through
  saved sales (#125), more permit cities (#128), onboarding (#51).
