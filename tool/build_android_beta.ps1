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
$pubspecPath = Join-Path $repositoryRoot 'pubspec.yaml'
# What testers see in App Distribution. Edit it with each release (or type
# new notes when the build asks), and commit it with the version bump.
$notesPath = Join-Path $PSScriptRoot 'android_beta_notes.txt'
$originalPubspec = $null
$uploaded = $false

try {
    Set-Location $repositoryRoot

    # Betas are built from finished code only: main, with nothing unsaved
    # in the app's code. Otherwise testers can get work in progress.
    $branch = (git rev-parse --abbrev-ref HEAD).Trim()
    if ($branch -ne 'main') {
        throw "This folder is on the '$branch' branch. Switch to main (git checkout main) before building a beta."
    }
    # Untracked files (like stray build folders) don't change the app.
    $unsaved = git status --porcelain --untracked-files=no -- lib assets android ios web pubspec.yaml pubspec.lock
    if ($unsaved) {
        throw "There are unsaved code changes, so this build wouldn't match main:`n$($unsaved -join "`n")"
    }

    # Android only installs a build over one with a lower build number, so
    # every beta takes the next one. Put back if the build or upload fails.
    $originalPubspec = [IO.File]::ReadAllText($pubspecPath)
    $versionMatch = [regex]::Match($originalPubspec, '(?m)^version:\s*(\S+)\+(\d+)')
    if (-not $versionMatch.Success) {
        throw 'Could not read the version from pubspec.yaml.'
    }
    $versionName = $versionMatch.Groups[1].Value
    $buildNumber = [int]$versionMatch.Groups[2].Value + 1
    $bumpedPubspec = $originalPubspec.Remove($versionMatch.Index, $versionMatch.Length).Insert(
        $versionMatch.Index, "version: $versionName+$buildNumber")
    [IO.File]::WriteAllText($pubspecPath, $bumpedPubspec, (New-Object Text.UTF8Encoding $false))
    $betaLabel = "$versionName ($buildNumber)"

    $notes = if (Test-Path $notesPath) { ([IO.File]::ReadAllText($notesPath)).Trim() } else { '' }
    Write-Host ''
    Write-Host "What's new in $betaLabel (from tool\android_beta_notes.txt):" -ForegroundColor Cyan
    Write-Host $(if ($notes) { $notes } else { '(none yet)' })
    Write-Host ''
    $typedNotes = (Read-Host 'Press Enter to use these notes, or type new ones').Trim()
    if ($typedNotes) {
        $notes = $typedNotes
        [IO.File]::WriteAllText($notesPath, "$notes`n", (New-Object Text.UTF8Encoding $false))
    }
    if (-not $notes) {
        throw 'Testers need notes. Type them when asked, or write them in tool\android_beta_notes.txt.'
    }
    $releaseNotes = "BuyMour beta ${betaLabel}: $notes"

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

    $uploaded = $true
    Write-Host ''
    Write-Host "SUCCESS: BuyMour beta ${betaLabel} is signed and uploaded." -ForegroundColor Green
    Write-Host "pubspec.yaml now says build $buildNumber. Commit it (and tool\android_beta_notes.txt) so the next beta goes higher."
}
catch {
    Write-Host ''
    Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    if (-not $uploaded -and $null -ne $originalPubspec) {
        [IO.File]::WriteAllText($pubspecPath, $originalPubspec, (New-Object Text.UTF8Encoding $false))
    }
    Remove-Item Env:BUYMOUR_ANDROID_KEYSTORE -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEYSTORE_PASSWORD -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEY_ALIAS -ErrorAction SilentlyContinue
    Remove-Item Env:BUYMOUR_ANDROID_KEY_PASSWORD -ErrorAction SilentlyContinue
    Write-Host ''
    Read-Host 'Press Enter to close this window'
}
