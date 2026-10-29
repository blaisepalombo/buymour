$ErrorActionPreference = 'Stop'

function Read-PlainTextSecret([string] $Prompt) {
    $secureValue = Read-Host $Prompt -AsSecureString
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureValue)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$keystorePath = Join-Path $env:USERPROFILE 'OneDrive\Documents\BuyMour\Signing\buymour-upload.jks'

try {
    Set-Location $repositoryRoot

    $versionLine = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*(\S+)\+(\d+)' | Select-Object -First 1
    if (-not $versionLine) {
        throw 'Could not read the version from pubspec.yaml.'
    }
    $betaLabel = "$($versionLine.Matches[0].Groups[1].Value) ($($versionLine.Matches[0].Groups[2].Value))"
    $releaseNotes = "BuyMour beta ${betaLabel}: sales near you (50 mi by default, change it in Filters), pick any city or ZIP to browse, and the map pin now matches the sale address. Please try setting your location, posting a sale, and the map."

    if ([string]::IsNullOrWhiteSpace($env:BUYMOUR_ANDROID_MAPS_API_KEY)) {
        $env:BUYMOUR_ANDROID_MAPS_API_KEY = Read-PlainTextSecret 'Enter the Android Maps API key'
    }

    # Play Integrity only vouches for Play Store installs, so App Distribution
    # builds prove themselves to App Check with reCAPTCHA. The site key isn't
    # secret; it ships inside the app ("BuyMour Android" in Fraud Defense).
    if ([string]::IsNullOrWhiteSpace($env:BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY)) {
        $env:BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY = '6LeoGQMuAAAAAFdrgOZBTZ8HjLfFKl9eNxdkqb5J'
    }

    $uploadPassword = Read-PlainTextSecret 'Enter the BuyMour Android upload-key password'
    if ([string]::IsNullOrEmpty($uploadPassword)) {
        throw 'The upload-key password cannot be empty.'
    }

    $env:BUYMOUR_ANDROID_KEYSTORE = $keystorePath
    $env:BUYMOUR_ANDROID_KEYSTORE_PASSWORD = $uploadPassword
    $env:BUYMOUR_ANDROID_KEY_ALIAS = 'buymour-upload'
    $env:BUYMOUR_ANDROID_KEY_PASSWORD = $uploadPassword

    Write-Host ''
    Write-Host "Building signed BuyMour beta ${betaLabel}..."
    flutter build apk --release `
        --dart-define="BUYMOUR_PLACES_API_KEY=$env:BUYMOUR_ANDROID_MAPS_API_KEY" `
        --dart-define="BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY=$env:BUYMOUR_ANDROID_RECAPTCHA_SITE_KEY"
    if ($LASTEXITCODE -ne 0) {
        throw 'Flutter release build failed.'
    }

    Write-Host ''
    Write-Host 'Uploading to Firebase App Distribution...'
    npx --yes firebase-tools@15.32.1 appdistribution:distribute `
        'build/app/outputs/flutter-apk/app-release.apk' `
        --app '1:888228261697:android:c313500010383748223bc0' `
        --groups 'buymour-beta-testers' `
        --release-notes $releaseNotes
    if ($LASTEXITCODE -ne 0) {
        throw 'Firebase App Distribution upload failed.'
    }

    Write-Host ''
    Write-Host "SUCCESS: BuyMour beta ${betaLabel} is signed and uploaded." -ForegroundColor Green
}
catch {
    Write-Host ''
    Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    Remove-Item Env:BUYMOUR_ANDROID_KEYSTORE -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEYSTORE_PASSWORD -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEY_ALIAS -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEY_PASSWORD -ErrorAction SilentlyContinue
    Write-Host ''
    Read-Host 'Press Enter to close this window'
}
