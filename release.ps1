# Publishes a new version to GitHub Releases.
#   1. Raise Version / AssemblyVersion in src\Program.cs and add the changes to CHANGELOG.md
#   2. Run:  powershell -ExecutionPolicy Bypass -File release.ps1
# Builds the app, commits and pushes the source, tags vX.Y.Z, waits for the Mac app that GitHub builds and
# uploads the installer, the portable exe, the Mac app and the bonding server script as download links.
# Needs git and the GitHub CLI (gh), signed in to the repository.
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$repo = 'veerahulverma/NetSpeedMonitor'

$m = Select-String -Path "$root\src\Program.cs" -Pattern 'Version = "([0-9.]+)"' | Select-Object -First 1
if (-not $m) { throw 'Version not found in src\Program.cs' }
$ver = $m.Matches[0].Groups[1].Value
$tag = "v$ver"

& gh release view $tag -R $repo *> $null
if ($LASTEXITCODE -eq 0) { throw "Release $tag already exists. Raise the version in src\Program.cs first." }

& "$root\build.ps1"

# Release notes = this version's section of CHANGELOG.md
$log = Get-Content "$root\CHANGELOG.md" -Raw -Encoding UTF8
$notes = [regex]::Match($log, "(?ms)^## $([regex]::Escape($ver))\b.*?(?=^## |\z)").Value
if (-not $notes) { $notes = "NetSpeed Monitor $ver" }
$notesFile = Join-Path $env:TEMP "nsm-notes-$ver.md"
Set-Content $notesFile $notes -Encoding UTF8

git -C $root add -A
git -C $root commit -m "NetSpeed Monitor $ver"
git -C $root tag $tag
git -C $root push origin HEAD $tag

# The Mac app can only be built on a Mac, so GitHub builds it (.github\workflows\mac.yml).
$sha = (git -C $root rev-parse HEAD).Trim()
$mac = Join-Path $env:TEMP "nsm-mac-$sha"
$dmg = "$mac\mac\dist\NetSpeedMonitor.dmg"
Write-Host 'Waiting for the Mac app...'
for ($i = 0; $i -lt 80 -and -not (Test-Path $dmg); $i++) {
    Start-Sleep 15
    $run = & gh run list -R $repo -w Mac -c $sha -L 1 --json databaseId -q '.[0].databaseId'
    if (-not $run) { continue }
    $found = & gh api "repos/$repo/actions/runs/$run/artifacts" -q '.artifacts[].name'
    if ($found -contains 'mac-macos-15-intel') { & gh run download $run -R $repo -n mac-macos-15-intel -D $mac }
}
if (-not (Test-Path $dmg)) { throw 'The Mac app did not arrive. Look at the Mac workflow on GitHub.' }

& gh release create $tag -R $repo --title "NetSpeed Monitor $ver" --notes-file $notesFile --latest `
    "$root\dist\NetSpeedMonitor-Setup.exe" "$root\dist\NetSpeedMonitor.exe" $dmg "$root\server\nsm-bond-server.py"
if ($LASTEXITCODE -ne 0) { throw 'gh release create failed' }
Write-Host "Published https://github.com/$repo/releases/tag/$tag"
