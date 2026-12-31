# Builds the rolling "unstable" Driftify distribution:
#   dist\Driftify-Mod-unstable.zip
#
# It builds driftify-core.asi from source, copies the mod package plus the
# installer, docs and reference source into a share-package layout, marks the
# zip with the source commit, and compresses it. The GitHub workflow
# (.github/workflows/unstable.yml) runs this on every push to main and uploads
# the zip to the rolling "unstable" pre-release.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\build_unstable.ps1
#   powershell -ExecutionPolicy Bypass -File tools\build_unstable.ps1 -SkipPluginBuild
param(
    [switch]$SkipPluginBuild,
    [string]$OutDir = ''
)
$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $OutDir) { $OutDir = Join-Path $repoRoot 'dist' }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path

if (-not $SkipPluginBuild) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'plugin\build.ps1')
    if ($LASTEXITCODE -ne 0) { throw "plugin build failed (exit $LASTEXITCODE)" }
}

$pkgSrc = Join-Path $repoRoot 'mod\packages\driftify'
$scriptPath = Join-Path $pkgSrc 'scripts\driftify.luau'
# VISE's default Luau package source limit is 256 KiB; a larger entry file is
# skipped at load ("over the 262144-byte source limit") and the whole mod
# silently disappears. Fail the build instead of shipping a zip that cannot
# load on a default VISE install.
$sourceLimitBytes = 262144
$scriptBytes = (Get-Item $scriptPath).Length
if ($scriptBytes -gt $sourceLimitBytes) {
    throw "driftify.luau is $scriptBytes bytes, over VISE's default $sourceLimitBytes-byte package source limit; trim it or move code into modules"
}
$asi = Join-Path $pkgSrc 'plugins\driftify-core.asi'
if (-not (Test-Path $asi)) {
    throw "built plugin missing: $asi (run plugin\build.ps1 first)"
}

$stageRoot = Join-Path $OutDir 'unstable'
$stage = Join-Path $stageRoot 'Driftify-Mod'
if (Test-Path $stageRoot) { Remove-Item $stageRoot -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null

function Copy-Into([string]$from, [string]$toRel) {
    $to = Join-Path $stage $toRel
    $dir = Split-Path $to -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    Copy-Item $from $to -Force
}

# Runtime package payload (same layout the installer expects).
Copy-Into (Join-Path $pkgSrc 'vise.mod.json') 'files\packages\driftify\vise.mod.json'
Copy-Into (Join-Path $pkgSrc 'scripts\driftify.luau') 'files\packages\driftify\scripts\driftify.luau'
# Package-local Luau modules (scripts\lib, loaded with require("@/<name>")).
$libSrc = Join-Path $pkgSrc 'scripts\lib'
if (Test-Path $libSrc) {
    Get-ChildItem -Path $libSrc -Recurse -File -Filter '*.luau' | ForEach-Object {
        $rel = $_.FullName.Substring($libSrc.Length).TrimStart('\')
        Copy-Into $_.FullName (Join-Path 'files\packages\driftify\scripts\lib' $rel)
    }
}
Copy-Into (Join-Path $pkgSrc 'modshop\driftify.modshop.json') 'files\packages\driftify\modshop\driftify.modshop.json'
Copy-Into $asi 'files\packages\driftify\plugins\driftify-core.asi'

# Installer and docs.
Copy-Into (Join-Path $repoRoot 'installer\Install-Driftify.ps1') 'Install-Driftify.ps1'
Copy-Into (Join-Path $repoRoot 'installer\Install-Driftify.bat') 'Install-Driftify.bat'
foreach ($doc in @('README.md', 'CHANGELOG.md', 'LICENSE', 'LICENSE-VISE-GPLv3.txt', 'NOTICE.md')) {
    Copy-Into (Join-Path $repoRoot $doc) $doc
}

# Reference plugin source (not needed to run the mod).
Copy-Into (Join-Path $repoRoot 'plugin\driftify_core.cpp') 'source\driftify-core\driftify_core.cpp'
Copy-Into (Join-Path $repoRoot 'plugin\driftify_overlay.hpp') 'source\driftify-core\driftify_overlay.hpp'
Copy-Into (Join-Path $repoRoot 'plugin\build.ps1') 'source\driftify-core\build.ps1'
Copy-Into (Join-Path $repoRoot 'third_party\vise\include\vise.h') 'source\third_party\vise\include\vise.h'
Copy-Into (Join-Path $repoRoot 'third_party\vise\LICENSE') 'source\third_party\vise\LICENSE'

# Stamp the build so a downloaded zip can be traced back to a commit.
$sha = $env:GITHUB_SHA
if (-not $sha) {
    try { $sha = (& 'C:\Program Files\Git\cmd\git.exe' -C $repoRoot rev-parse HEAD 2>$null | Select-Object -First 1) } catch { $sha = $null }
}
if (-not $sha) { $sha = 'unknown' }
$builtUtc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss') + ' UTC'
$stamp = @(
    'Driftify - unstable build',
    "Commit: $sha",
    "Built:  $builtUtc"
)
if ($env:GITHUB_RUN_ID) {
    $stamp += "Run:    $($env:GITHUB_SERVER_URL)/$($env:GITHUB_REPOSITORY)/actions/runs/$($env:GITHUB_RUN_ID)"
}
$stamp += 'This is a rolling pre-release rebuilt from main on every push.'
$stampPath = Join-Path $stage 'BUILD-UNSTABLE.txt'
[System.IO.File]::WriteAllLines($stampPath, [string[]]$stamp, (New-Object System.Text.UTF8Encoding($false)))

$zip = Join-Path $OutDir 'Driftify-Mod-unstable.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal
Get-Item $zip | Select-Object FullName, Length, LastWriteTime
