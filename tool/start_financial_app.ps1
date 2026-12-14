# Starts Financial App on a machine that gets its builds through Dropbox
# (e.g. the laptop), updating the local copy first when a new one is there.
#
# release_windows.ps1 publishes each build to <Dropbox>\FinancialApp:
#   releases\<id>\...   the build
#   latest.txt          first line: <id>; then one "<relative path>|<size>"
#                       line per file, so we can tell when Dropbox has
#                       downloaded the whole build (files arrive in any order)
#   start_financial_app.ps1   this script
#
# The app runs from a local copy (%LOCALAPPDATA%\FinancialApp\app), never from
# Dropbox, so syncing never meets locked or half-written files.
#
# Run once with -Install to create the desktop shortcut. Saved as UTF-8 with
# BOM: Windows PowerShell 5.1 misreads the Greek text otherwise.
param([switch]$Install)

$ErrorActionPreference = 'Stop'
$source = $PSScriptRoot
$localRoot = Join-Path $env:LOCALAPPDATA 'FinancialApp'
$app = Join-Path $localRoot 'app'
$installed = Join-Path $localRoot 'installed.txt'
$exe = Join-Path $app 'financial_app.exe'

Add-Type -AssemblyName System.Windows.Forms
function Show-Message([string]$text) {
  [System.Windows.Forms.MessageBox]::Show($text, 'Financial App') | Out-Null
}

function Test-Complete([string[]]$manifest, [string]$folder) {
  foreach ($line in $manifest) {
    $parts = $line -split '\|'
    if ($parts.Count -ne 2) { continue }
    $file = Join-Path $folder $parts[0]
    if (-not (Test-Path -LiteralPath $file)) { return $false }
    if ((Get-Item -LiteralPath $file).Length -ne [long]$parts[1]) { return $false }
  }
  return $true
}

function Update-App {
  $latestFile = Join-Path $source 'latest.txt'
  if (-not (Test-Path -LiteralPath $latestFile)) { return }
  $lines = @(Get-Content -LiteralPath $latestFile -Encoding UTF8)
  if ($lines.Count -lt 2) { return }
  $id = $lines[0].Trim()
  $current = if (Test-Path -LiteralPath $installed) {
    (Get-Content -LiteralPath $installed -Raw).Trim()
  } else { '' }
  if ($id -eq $current) { return }

  $folder = Join-Path $source "releases\$id"
  # Wait a little for Dropbox to finish downloading; otherwise keep the
  # installed version and update on a later start.
  $deadline = (Get-Date).AddSeconds($(if (Test-Path -LiteralPath $exe) { 15 } else { 120 }))
  while (-not (Test-Complete $lines[1..($lines.Count - 1)] $folder)) {
    if ((Get-Date) -gt $deadline) { return }
    Start-Sleep -Seconds 2
  }
  New-Item -ItemType Directory -Force $app | Out-Null
  robocopy $folder $app /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "Η αντιγραφή απέτυχε (robocopy $LASTEXITCODE)." }
  Set-Content -LiteralPath $installed -Value $id -Encoding UTF8
}

try {
  $running = Get-Process financial_app -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($running) {
    # Already open, perhaps in the background. Since v1.7.7 starting it again
    # only brings that window back (it holds this mutex); an older one would
    # open a second copy on the same database.
    $mutex = $null
    if ([System.Threading.Mutex]::TryOpenExisting('Local\FinancialApp.SingleInstance', [ref]$mutex)) {
      $mutex.Dispose()
      Start-Process -FilePath $running.Path
    } else {
      Show-Message 'Το Financial App είναι ήδη ανοιχτό.'
    }
    exit
  }
  Update-App
  if (-not (Test-Path -LiteralPath $exe)) {
    Show-Message 'Δεν βρέθηκε έκδοση της εφαρμογής. Περιμένετε να συγχρονιστεί το Dropbox και δοκιμάστε ξανά.'
    exit 1
  }
  if ($Install) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut((Join-Path $desktop 'Financial App.lnk'))
    $link.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    $link.WorkingDirectory = $app
    $link.IconLocation = "$exe,0"
    $link.Description = 'Financial App'
    $link.Save()
  }
  Start-Process -FilePath $exe -WorkingDirectory $app
}
catch {
  Show-Message "Αποτυχία εκκίνησης: $($_.Exception.Message)"
  exit 1
}
