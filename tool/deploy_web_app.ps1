# Builds the BuyMour web app and publishes it to the buymour-app Hosting site
# (https://buymour-app.web.app, and app.buymour.com once its DNS is set up).
# Reuses the public, referrer-restricted web Maps key from web/index.html for
# address suggestions, and the public "BuyMour Web" reCAPTCHA key for App Check
# (override it with BUYMOUR_RECAPTCHA_SITE_KEY). That key only accepts
# buymour.com and app.buymour.com, not buymour-app.web.app.
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repositoryRoot

$index = Get-Content 'web\index.html' -Raw
if ($index -notmatch 'maps/api/js\?key=([A-Za-z0-9_-]+)') {
    throw 'No Maps key found in web/index.html.'
}
$defines = @("--dart-define=BUYMOUR_PLACES_API_KEY=$($Matches[1])")
$recaptchaSiteKey = $env:BUYMOUR_RECAPTCHA_SITE_KEY
if ([string]::IsNullOrWhiteSpace($recaptchaSiteKey)) {
    $recaptchaSiteKey = '6Lf2qwMuAAAAANpecITfMl_Yd2Pht4TA7YNX-JkU'
}
$defines += "--dart-define=BUYMOUR_RECAPTCHA_SITE_KEY=$recaptchaSiteKey"

Write-Host 'Building the BuyMour web app...'
flutter build web --release @defines
if ($LASTEXITCODE -ne 0) { throw 'Flutter web build failed.' }

Write-Host 'Publishing to buymour-app...'
npx --yes firebase-tools@15.32.1 deploy --only hosting:buymour-app --project buymour
if ($LASTEXITCODE -ne 0) { throw 'Firebase Hosting deploy failed.' }

Write-Host 'WEB_APP_DEPLOYED: https://buymour-app.web.app' -ForegroundColor Green
