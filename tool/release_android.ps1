# Builds the Android release APK, copies it to <Dropbox>\FinancialApp\android
# and attaches it to the GitHub release the phone updates itself from.
#
# The APK is signed with the release key named in android/key.properties
# (git-ignored; the key itself is outside the repository). Android installs
# an update only over an app signed with the same key: keep a backup of it.
param(
  [string]$Version = '1.4.4',
  [int]$BuildNumber = 122,
  # Skip the GitHub release the installed apps update themselves from.
  [switch]$NoGitHub,
  # Do not install over USB (the phone then updates itself from GitHub).
  [switch]$NoInstall
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path -LiteralPath (Join-Path $project 'android\key.properties'))) {
  throw 'android\key.properties is missing: the APK would be signed with a debug key.'
}

Push-Location $project
try {
  flutter build apk --release --split-per-abi --build-name=$Version --build-number=$BuildNumber
  if ($LASTEXITCODE -ne 0) { throw "flutter build apk failed ($LASTEXITCODE)." }
}
finally {
  Pop-Location
}

$dropbox = $null
foreach ($folder in @($env:LOCALAPPDATA, $env:APPDATA)) {
  $info = Join-Path $folder 'Dropbox\info.json'
  if (Test-Path -LiteralPath $info) {
    $json = Get-Content -LiteralPath $info -Raw | ConvertFrom-Json
    $dropbox = if ($json.personal) { $json.personal.path } else { $json.business.path }
    break
  }
}
if (-not $dropbox) { throw 'Dropbox folder not found.' }

# arm64 covers every current phone.
$apk = Join-Path $project 'build\app\outputs\flutter-apk\app-arm64-v8a-release.apk'
$target = Join-Path $dropbox 'FinancialApp\android'
New-Item -ItemType Directory -Force $target | Out-Null
Get-ChildItem -LiteralPath $target -Filter 'FinancialApp-*.apk' | Remove-Item -Force
$name = "FinancialApp-v$Version.apk"
Copy-Item -LiteralPath $apk -Destination (Join-Path $target $name)
Write-Host "Published $name to $target"

# Publish to GitHub: the phone offers the update at its next start.
if (-not $NoGitHub) {
  . (Join-Path $PSScriptRoot 'github_release.ps1')
  $upload = Join-Path $project "build\$name"
  Copy-Item -LiteralPath $apk -Destination $upload -Force
  Publish-GitHubRelease $Version $upload
}

# Install straight onto a phone connected by USB (with USB debugging and,
# on Xiaomi, "Install via USB" enabled).
$sdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\sdk' }
$adb = Join-Path $sdk 'platform-tools\adb.exe'
if ($NoInstall) {
  Write-Host 'Skipping the USB install.'
}
elseif (Test-Path -LiteralPath $adb) {
  $devices = & $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\tdevice$' }
  foreach ($line in $devices) {
    $serial = ($line -split '\t')[0]
    Write-Host "Installing on $serial..."
    & $adb -s $serial install -r $apk
  }
  if (-not $devices) { Write-Host 'No phone connected by USB; install from Dropbox.' }
}
