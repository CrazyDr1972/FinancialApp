# Attaches a build to the GitHub release v<Version>, creating the release
# when it is missing. The installed apps check the latest release at start
# and update themselves from it (lib/data/updater.dart), so the files must
# keep the names they look for:
#   FinancialApp-v<Version>-windows.zip   FinancialApp-v<Version>.apk
# The repository is public: never attach anything with personal data.
function Publish-GitHubRelease([string]$Version, [string]$File) {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Warning 'gh (GitHub CLI) not found: the build was not published to GitHub.'
    return
  }
  $tag = "v$Version"
  & gh release view $tag *> $null
  if ($LASTEXITCODE -eq 0) {
    & gh release upload $tag $File --clobber
  }
  else {
    & gh release create $tag $File --title "Financial App $tag" --notes "Financial App $tag" --latest
  }
  if ($LASTEXITCODE -ne 0) { throw "Publishing to GitHub failed ($LASTEXITCODE)." }
  Write-Host "Published $(Split-Path -Leaf $File) to GitHub release $tag"
}
