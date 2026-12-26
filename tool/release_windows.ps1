param(
  [string]$Version = '2.2.5',
  [int]$BuildNumber = 203,
  # Skip copying the build to Dropbox for the other Windows machines.
  [switch]$NoPublish,
  # Skip the GitHub release the installed apps update themselves from.
  [switch]$NoGitHub
)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $project 'build\windows\x64\runner\Release\financial_app.exe'
$icon = Join-Path $project 'assets\app_icon.ico'
$desktop = [Environment]::GetFolderPath('Desktop')

Get-Process financial_app -ErrorAction SilentlyContinue | Stop-Process -Force
Push-Location $project
try {
  flutter build windows --release --build-name=$Version --build-number=$BuildNumber
  # Never publish what is left in the folder from an earlier build.
  if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed ($LASTEXITCODE)." }
}
finally {
  Pop-Location
}

# Keep one Financial App shortcut while leaving unrelated desktop links untouched.
$shortcut = Join-Path $desktop 'Financial App.lnk'
if (-not (Test-Path -LiteralPath $shortcut)) {
  $legacy = Get-ChildItem -LiteralPath $desktop -Filter 'Financial App v*.lnk' -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
  if ($legacy) {
    Move-Item -LiteralPath $legacy.FullName -Destination $shortcut
  }
}

Get-ChildItem -LiteralPath $desktop -Filter 'Financial App v*.lnk' -File -ErrorAction SilentlyContinue |
  Remove-Item -Force

$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($shortcut)
$link.TargetPath = $exe
$link.WorkingDirectory = $project
$link.IconLocation = "$icon,0"
$link.Description = "Financial App v$Version"
$link.Save()

# Publish the build to <Dropbox>\FinancialApp for the other Windows machines,
# which start the app through start_financial_app.ps1 (see there).
function Get-DropboxPath {
  foreach ($folder in @($env:LOCALAPPDATA, $env:APPDATA)) {
    $info = Join-Path $folder 'Dropbox\info.json'
    if (Test-Path -LiteralPath $info) {
      $json = Get-Content -LiteralPath $info -Raw | ConvertFrom-Json
      if ($json.personal) { return $json.personal.path }
      if ($json.business) { return $json.business.path }
    }
  }
  return $null
}

$dropbox = if ($NoPublish) { $null } else { Get-DropboxPath }
if ($dropbox) {
  $release = Split-Path -Parent $exe
  $root = Join-Path $dropbox 'FinancialApp'
  $id = "v$Version+$BuildNumber-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
  $target = Join-Path $root "releases\$id"
  New-Item -ItemType Directory -Force $target | Out-Null
  # The private seed stays out: other machines get the data through sync.
  robocopy $release $target /E /XF register.csv /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Copy to Dropbox failed (robocopy $LASTEXITCODE)." }
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'start_financial_app.ps1') -Destination $root -Force
  $manifest = Get-ChildItem -LiteralPath $target -Recurse -File | ForEach-Object {
    "$($_.FullName.Substring($target.Length + 1))|$($_.Length)"
  }
  # Written last: names the newest build and lists its files, so a machine
  # can tell when Dropbox has brought all of them.
  Set-Content -LiteralPath (Join-Path $root 'latest.txt') -Value (@($id) + $manifest) -Encoding UTF8
  # Keep the three newest builds. One that Dropbox (or a running app) holds
  # is left for the next release.
  Get-ChildItem -LiteralPath (Join-Path $root 'releases') -Directory |
    Sort-Object CreationTime -Descending | Select-Object -Skip 3 |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "Published $id to $root"
}

# Publish to GitHub: the installed apps download it at their next start.
if (-not $NoGitHub) {
  . (Join-Path $PSScriptRoot 'github_release.ps1')
  $release = Split-Path -Parent $exe
  $staging = Join-Path $project 'build\github-windows'
  $zip = Join-Path $project "build\FinancialApp-v$Version-windows.zip"
  if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
  # The private seed stays out: the repository and its releases are public.
  robocopy $release $staging /E /XF register.csv /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Copy for GitHub failed (robocopy $LASTEXITCODE)." }
  if (Get-ChildItem -LiteralPath $staging -Recurse -File -Include *.csv, *.zip, *.db, *.sqlite) {
    throw 'The build contains data files; not publishing it to GitHub.'
  }
  if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::CreateFromDirectory($staging, $zip)
  Remove-Item -LiteralPath $staging -Recurse -Force
  Publish-GitHubRelease $Version $zip
}

Start-Process -FilePath $exe -WorkingDirectory $project
