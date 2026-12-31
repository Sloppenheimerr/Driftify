# Install-Driftify.ps1 - installs ONLY the Driftify mod package into VISE.
# One installer for every VISE 1.2.x install it can find (the VISE root is the
# folder that holds vise_core.dll, plugins\ and scripts\):
#   * Vodka Continued        : %LOCALAPPDATA%\vodka-continued
#   * LMB / LarpMoreBetter v0.9.x : %LOCALAPPDATA%\larp-more-better        (VISE root moved to the LMB folder)
#   * LMB / LarpMoreBetter v0.8.x : %LOCALAPPDATA%\larp-more-better\bin    (older LMB layout)
# The package always goes to <VISE root>\packages\driftify\.
# By default it installs into every target found. Driftify never bundles or
# replaces VISE core, plugin, profile or ui_kit files.
#
# Usage: right-click > Run with PowerShell, or run Install-Driftify.bat
# Optional switches:
#   -TargetDir "C:\path\to\vise-root"  install only into this VISE root (the folder with vise_core.dll)
#   -NoVodka                           skip the Vodka Continued install
#   -NoLmb                             skip the LMB install
#   -Force                             install even if the VISE version is not 1.2.x
param(
    [string]$TargetDir = '',
    [switch]$NoVodka,
    [switch]$NoLmb,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'files\packages\driftify'

if (-not (Test-Path $src)) {
    Write-Host "Driftify package payload missing: $src" -ForegroundColor Red
    exit 1
}

function Get-ViseVersion {
    param([string]$Root)
    $bundle = Join-Path $Root 'vise-bundle.json'
    if (Test-Path $bundle) {
        try { return [string](Get-Content $bundle -Raw | ConvertFrom-Json).version } catch { }
    }
    return ''
}

function Test-Vise12 {
    param([string]$Version)
    if ($Version -match '^(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        $minor = [int]$Matches[2]
        return ($major -gt 1) -or ($major -eq 1 -and $minor -ge 2)
    }
    return $false
}

function Get-TargetName {
    param([string]$Root)
    $parent = Split-Path $Root -Parent
    if ((Split-Path $Root -Leaf) -ieq 'bin' -and (Split-Path $parent -Leaf) -match 'larp|LMB') { return 'LMB (LarpMoreBetter)' }
    if ((Split-Path $Root -Leaf) -match 'larp') { return 'LMB (LarpMoreBetter)' }
    return 'Vodka Continued'
}

# Build the list of candidate VISE roots.
$candidates = @()
if ($TargetDir -ne '') {
    if (-not (Test-Path $TargetDir)) {
        Write-Host "Target folder not found: $TargetDir" -ForegroundColor Red
        exit 1
    }
    $candidates += @{ Name = (Get-TargetName ([System.IO.Path]::GetFullPath($TargetDir))); Root = [System.IO.Path]::GetFullPath($TargetDir) }
} else {
    if (-not $NoVodka) {
        $candidates += @{ Name = 'Vodka Continued'; Root = (Join-Path $env:LOCALAPPDATA 'vodka-continued') }
    }
    if (-not $NoLmb) {
        # LMB v0.9.x: VISE root is the LMB folder itself. Older LMB: VISE root is bin\.
        $candidates += @{ Name = 'LMB (LarpMoreBetter)'; Root = (Join-Path $env:LOCALAPPDATA 'larp-more-better') }
        $candidates += @{ Name = 'LMB (LarpMoreBetter, v0.8 and older)'; Root = (Join-Path $env:LOCALAPPDATA 'larp-more-better\bin') }
    }
}

$anyInstalled = $false
$anyTargetFound = $false
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

foreach ($t in $candidates) {
    $target = $t.Root
    $name = $t.Name
    Write-Host ""
    Write-Host ("=== " + $name + "  :  " + $target)

    if (-not (Test-Path $target)) {
        if ($TargetDir -ne '') { Write-Host "Target not found: $target" -ForegroundColor Red }
        else { Write-Host "Not present (skipped)." -ForegroundColor DarkGray }
        continue
    }

    $missing = @()
    foreach ($rel in @('vise_core.dll', 'plugins\vise-luau.asi')) {
        if (-not (Test-Path (Join-Path $target $rel))) { $missing += $rel }
    }
    if ($missing.Count -gt 0) {
        Write-Host ("Not a VISE root here (missing: " + ($missing -join ', ') + ") - skipped.") -ForegroundColor DarkGray
        continue
    }
    $anyTargetFound = $true

    $ver = Get-ViseVersion $target
    if (-not (Test-Vise12 $ver)) {
        $shown = if ($ver -ne '') { $ver } else { 'unknown' }
        if (-not $Force) {
            Write-Host ("VISE " + $shown + " found - Driftify needs VISE 1.2.x here.") -ForegroundColor Yellow
            Write-Host "Update VISE to 1.2.x in this folder (for LMB: Install-VISE.cmd /install `"$target`"), then run this installer again (-Force overrides)." -ForegroundColor Yellow
            continue
        }
        Write-Host ("Warning: VISE " + $shown + " is not 1.2.x - installing anyway (-Force).") -ForegroundColor Yellow
    } elseif ($ver -ne '') {
        Write-Host ("VISE " + $ver + " detected.") -ForegroundColor Green
    }

    $backup = Join-Path $target ("_driftify_backup_" + $stamp)
    $backupUsed = $false
    $copied = 0
    $backed = 0
    $removed = 0

    # Stray Driftify files: older flat installs (scripts\driftify.luau +
    # mods\modshop\driftify.modshop.json) and files unpacked loose into the VISE
    # root instead of packages\driftify\ (scripts\driftify.luau, scripts\lib\...,
    # plugins\driftify-core.asi, modshop\..., vise.mod.json). Move them to the
    # backup so only packages\driftify\ loads. Saved tiers in
    # scripts\.data\driftify.json are kept (same storage id).
    $stray = @(
        'scripts\driftify.luau',
        'scripts\lib\driftify_scoring.luau',
        'scripts\lib\drift',
        'plugins\driftify-core.asi',
        'mods\modshop\driftify.modshop.json',
        'modshop\driftify.modshop.json'
    )
    foreach ($rel in $stray) {
        $old = Join-Path $target $rel
        if (Test-Path $old) {
            $bak = Join-Path $backup $rel
            $bakDir = Split-Path $bak -Parent
            if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
            Copy-Item $old $bak -Recurse -Force
            $backupUsed = $true
            $backed++
            Remove-Item $old -Recurse -Force
            $removed++
        }
    }
    $strayManifest = Join-Path $target 'vise.mod.json'
    if ((Test-Path $strayManifest -PathType Leaf) -and ((Get-Content $strayManifest -Raw) -match '"id"\s*:\s*"driftify"')) {
        Copy-Item $strayManifest (Join-Path $backup 'vise.mod.json') -Force
        $backupUsed = $true
        $backed++
        Remove-Item $strayManifest -Force
        $removed++
    }

    # Copy ONLY the Driftify package (no VISE core, plugins, profiles, ui_kit or config).
    Get-ChildItem -Path $src -Recurse -File | ForEach-Object {
        $relInPkg = $_.FullName.Substring($src.Length).TrimStart('\')
        $rel = Join-Path 'packages\driftify' $relInPkg
        $dst = Join-Path $target $rel
        $dstDir = Split-Path $dst -Parent
        if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
        if (Test-Path $dst) {
            $bak = Join-Path $backup $rel
            $bakDir = Split-Path $bak -Parent
            if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
            Copy-Item $dst $bak -Force
            $backupUsed = $true
            $backed++
        }
        Copy-Item $_.FullName $dst -Force
        $copied++
    }

    $anyInstalled = $true
    Write-Host ("Installed Driftify into: " + (Join-Path $target 'packages\driftify')) -ForegroundColor Green
    Write-Host ("Files copied: " + $copied + "   Previous files backed up: " + $backed + "   Legacy flat files moved: " + $removed)
    if ($backupUsed) { Write-Host ("Backup folder: " + $backup) }
}

Write-Host ""
if (-not $anyInstalled) {
    Write-Host "Driftify was not installed." -ForegroundColor Red
    if (-not $anyTargetFound) {
        Write-Host ("No VISE install was found. Looked for: " + (($candidates | ForEach-Object { $_.Root }) -join ' ; ')) -ForegroundColor Yellow
        Write-Host "Install VISE 1.2.x into Vodka Continued or LMB first, or pass -TargetDir <vise-root>." -ForegroundColor Yellow
    }
    exit 1
}

Write-Host "VISE itself was not modified (existing VISE 1.2.x install is used)." -ForegroundColor Green
Write-Host "Start the game through Vodka Continued or the LMB launcher (larp-launcher.exe), wait for VISE to load, then press F5 to open Driftify."
Write-Host "(Insert opens the main VISE menu. Gamepad: LB + D-Pad Right opens Driftify.)"
