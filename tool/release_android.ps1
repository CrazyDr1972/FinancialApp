# Builds the Android release APK and copies it to <Dropbox>\FinancialApp\android,
# to install on the phone from the Dropbox app.
#
# The APK is signed with this machine's debug key: Android installs an update
# only over an app signed with the same key, so build the phone's updates here.
param(
  [string]$Version = '1.2.0',
  [int]$BuildNumber = 98
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot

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
