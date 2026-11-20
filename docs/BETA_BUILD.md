# BuyMour beta builds

## Android release signing

BuyMour release builds never use Flutter's shared debug key. Keep the production
keystore outside this repository, back it up in a password manager or secure
vault, and set these environment variables before building:

```powershell
$env:BUYMOUR_ANDROID_MAPS_API_KEY = "<Android-restricted Maps key>"
$env:BUYMOUR_ANDROID_KEYSTORE = "C:\secure\buymour-upload.jks"
$env:BUYMOUR_ANDROID_KEYSTORE_PASSWORD = "<keystore password>"
$env:BUYMOUR_ANDROID_KEY_ALIAS = "buymour-upload"
$env:BUYMOUR_ANDROID_KEY_PASSWORD = "<key password>"
flutter build appbundle --release
```

The same restricted mobile key is also passed to BuyMour as
`BUYMOUR_PLACES_API_KEY` during release builds. In Google Cloud, allow both the
platform's Maps SDK and **Places API (New)** on the Android and iOS keys. Keep
the existing Android package/signing-certificate and iOS bundle-ID application
restrictions in place.

The signed Android App Bundle is written to
`build/app/outputs/bundle/release/app-release.aab`. If any signing value is
missing, the release build stops instead of silently producing a debug-signed
artifact.

## Firebase App Distribution

The Android beta channel is Firebase App Distribution for Firebase project
`buymour`. First open App Distribution in the Firebase console and complete its
one-time **Get started** step. Firebase shows the account's contact email to
invited testers, so verify that address before continuing. Then create the
`BuyMour beta testers` group once and distribute the signed APK to its generated
`buymour-beta-testers` alias:

```powershell
npx --yes firebase-tools@15.32.1 appdistribution:group:create "BuyMour beta testers" buymour-beta-testers --project buymour
```

Tester email addresses are managed in the Firebase console and are not stored
in Git.

### Releasing an Android beta (Codemagic, in the cloud)

The usual way: edit `tool/android_beta_notes.txt` for the release and merge it
to `main`, then in Codemagic choose **Start new build**, branch `main`, and
the **Android beta** workflow. It checks and tests the app, builds a signed
APK, and sends it to the `buymour-beta-testers` group with those notes. No
Android SDK is needed on your computer, and there's no version bump to commit:
the build number is `pubspec.yaml`'s plus the workflow's run count.

One-time setup at codemagic.io (the app is already connected):

1. **Team settings > Code signing identities > Android keystores:** upload
   `buymour-upload.jks`, enter its password, key alias `buymour-upload`, and
   key password, and name it exactly `buymour_upload`.
2. **Google Cloud > IAM & Admin > Service accounts** (project `buymour`):
   create a service account, give it the **Firebase App Distribution Admin**
   role, and download a JSON key.
3. **App settings > Environment variables:** create the group
   `buymour_android` with `BUYMOUR_ANDROID_MAPS_API_KEY` (the Android Maps
   key) and `FIREBASE_SERVICE_ACCOUNT` (the whole JSON file's contents), both
   marked **Secret**. Then delete the downloaded JSON file.

### Releasing an Android beta (on your computer)

The backup, which needs the Android SDK. Run the beta script from `main` with
no unsaved code changes:

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\build_android_beta.ps1
```

It bumps the build number in `pubspec.yaml`, shows the tester notes from
`tool/android_beta_notes.txt` (press Enter to keep them or type new ones,
which are saved back to the file), asks for the Maps key if it isn't set and
for the upload-key password, then builds, signs, and uploads the APK to the
`buymour-beta-testers` group. If anything fails, the build number goes back.
After **SUCCESS**, commit `pubspec.yaml` and the notes file so the next beta
goes higher.

## Device smoke test

Perform this path on both a physical Android device and a physical iPhone:

1. Fresh install starts successfully.
2. List and map load the same real sales.
3. Sale details and every uploaded photo open.
4. Directions launch the correct destination.
5. A complete listing with photos posts.
6. The organizer edits, then ends or deletes it.
7. Expired or deleted data disappears for shoppers.
8. Offline and failed-upload states explain what happened and how to retry.

Record the device model, OS version, build number, date, and result in issue #5.
iPhone builds must be signed and produced on macOS (locally or in CI) before
they can be installed on an iPhone or iPad.

## iPhone preflight

The manual **iOS preflight** GitHub Action checks the iPhone project on a cloud
Mac without signing or uploading the app. It catches iOS compilation problems
before App Store Connect access is available.

1. Open the repository's **Actions** tab on GitHub.
2. Select **iOS preflight**.
3. Choose **Run workflow** and run it from the intended branch.
4. Confirm that **Compile iPhone app** finishes with a green check.

The workflow is manual so a private repository does not spend macOS runner
minutes on every push. It uses the placeholder Maps configuration only to
compile; it does not produce an installable beta or expose the real Maps key.

The preflight remains useful for checking iOS compilation without uploading a
beta. Use the signed TestFlight workflow below for installable builds.

## TestFlight beta

The manual **TestFlight beta** GitHub Action builds a signed IPA on a cloud Mac
and uploads it to App Store Connect. It checks the app and runs all automated
tests before building. Each new workflow run uses its GitHub run number as the
iOS build number.

The repository must contain these GitHub Actions secrets:

- `APP_STORE_CONNECT_ISSUER_ID`
- `APP_STORE_CONNECT_KEY_ID`
- `APP_STORE_CONNECT_PRIVATE_KEY`
- `BUYMOUR_IOS_MAPS_API_KEY`
- `IOS_DISTRIBUTION_CERTIFICATE_BASE64`
- `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD`
- `IOS_PROVISIONING_PROFILE_BASE64`

To distribute a beta:

1. Open the repository's **Actions** tab on GitHub.
2. Select **TestFlight beta**.
3. Choose **Run workflow** from `main`. The **Mac to build on** menu defaults
   to Apple silicon (`macos-26`), which is fastest. If the job stays queued for
   more than a few minutes, cancel it and run again with `macos-26-intel`.
4. Confirm that **Build and upload iPhone beta** finishes with a green check.
5. Wait for Apple to process the build, then open BuyMour's **TestFlight** tab
   in App Store Connect and assign the build to the intended internal testers.

The workflow also preserves the signed IPA as a private GitHub artifact for 14
days. Apple signing files exist only temporarily on the runner and are removed
after every run.

The workflow uses one past the newest TestFlight build number when that's
higher than the run number, so it never collides with a Codemagic build. It
looks this up with BuyMour's Apple ID (`6821060329`).

### Backup: Codemagic

When GitHub's Mac minutes run out, `codemagic.yaml` builds the same signed IPA
on Codemagic's free tier (500 Mac minutes a month) and uploads it to App Store
Connect. Its build number is always one past the newest TestFlight build.

One-time setup at codemagic.io:

1. Sign up with GitHub and add the `blaisepalombo/buymour` repository.
2. **Team settings > Integrations > Developer Portal:** add the App Store
   Connect API key (issuer ID, key ID and the `.p8` file) and name it exactly
   `BuyMour App Store Connect`.
3. **Team settings > Code signing identities:** upload the Apple Distribution
   certificate (`.p12` and its password), then fetch or upload the
   `BuyMour App Store` provisioning profile for `com.buymour.app`.
4. **App settings > Environment variables:** create the group `buymour_ios`
   with `BUYMOUR_IOS_MAPS_API_KEY` (marked secret).

To build: open the app in Codemagic, choose **Start new build**, pick `main`
and the **iPhone TestFlight beta** workflow. Then assign the build to testers
in App Store Connect as above.

### After every iPhone build

1. In App Store Connect > TestFlight, open the new build. If it shows
   **Ready to Submit** with no groups, it isn't on anyone's phone yet.
2. Fill in **What to Test**.
3. Add it to **BuyMour Internal** (installable right away) and **BuyMour Beta
   Testers** (external: Apple runs a quick Beta App Review first).
4. If asked about encryption, answer **No** (the app only uses standard
   HTTPS).

### Troubleshooting: "Could not resolve package dependencies"

Every FlutterFire package pins an exact Firebase Apple SDK version in its
`Package.swift`, and Xcode fails if two packages pin different ones (for
example `firebase_core` on 12.19.3 and `firebase_storage` on 12.19.0). When
bumping one Firebase package, bump the others to releases from the same day,
then check that they agree:

```bash
grep -h "firebaseSdkVersion" ~/.pub-cache/hosted/pub.dev/{firebase_*,cloud_*}-*/ios/*/Package.swift
```

On Windows the pub cache is `%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev`.

## Web app (app.buymour.com)

The web app is a second Firebase Hosting site, `buymour-app`
(https://buymour-app.web.app). buymour.com stays the landing page. To publish
the current branch:

```powershell
.\tool\deploy_web_app.ps1
```

The script builds Flutter web with the address-suggestion key from
`web/index.html` and the **BuyMour Web** reCAPTCHA key for App Check, then
deploys only `hosting:buymour-app`. Set `BUYMOUR_RECAPTCHA_SITE_KEY` to use a
different key.

One-time console setup:

1. **Google Cloud > APIs & Services > Credentials:** add
   `https://buymour-app.web.app/*` and `https://app.buymour.com/*` to the web
   Maps key's website restrictions, or the map and address search fail.
2. **Firebase > Authentication > Settings > Authorized domains:** add
   `buymour-app.web.app` and `app.buymour.com` so sign-in popups work.
3. **Firebase > Hosting > buymour-app > Add custom domain:** enter
   `app.buymour.com`, then add the DNS records it shows at the DNS provider
   (set them to DNS only, not proxied). The certificate can take up to a day.
