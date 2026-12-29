# Install-Driftify.ps1 - installs ONLY the Driftify mod package into VISE.
# Requires VISE 1.2.x (Windows x64) to already be installed in
# %LOCALAPPDATA%\vodka-continued. Driftify does not bundle or replace any VISE
# core, plugin, profile or ui_kit files.
# Usage: right-click > Run with PowerShell, or run Install-Driftify.bat
$ErrorActionPreference = 'Stop'

$target = Join-Path $env:LOCALAPPDATA 'vodka-continued'
$src = Join-Path $PSScriptRoot 'files\packages\driftify'

if (-not (Test-Path $target)) {
    Write-Host ""
    Write-Host "Vodka Continued / VISE folder not found:" -ForegroundColor Red
    Write-Host "  $target"
    Write-Host ""
    Write-Host "Install VISE 1.2.x first (https://github.com/letilav0/VISE/releases), run the game once, then run this installer again." -ForegroundColor Yellow
    exit 1
}
if (-not (Test-Path $src)) {
    Write-Host "Driftify package payload missing: $src" -ForegroundColor Red
    exit 1
}

# Driftify runs on stock VISE 1.2.x: it needs the VISE core, the Luau plugin
# and VISE's bundled ui_kit scripts. No VISE files are supplied by this zip.
$missing = @()
foreach ($rel in @('vise_core.dll', 'plugins\vise-luau.asi', 'scripts\lib\ui_kit.luau')) {
    if (-not (Test-Path (Join-Path $target $rel))) { $missing += $rel }
}
if ($missing.Count -gt 0) {
    Write-Host ""
    Write-Host "VISE 1.2.x was not found in:" -ForegroundColor Red
    Write-Host "  $target"
    Write-Host ("Missing: " + ($missing -join ', ')) -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Driftify is only the mod package (packages\driftify) and does not bundle VISE." -ForegroundColor Yellow
    Write-Host "Install/update VISE 1.2.x from https://github.com/letilav0/VISE/releases first, then run this installer again."
    exit 1
}
$bundle = Join-Path $target 'vise-bundle.json'
if (Test-Path $bundle) {
    try {
        $v = (Get-Content $bundle -Raw | ConvertFrom-Json).version
        if ($v -and ($v -notmatch '^1\.2\.')) {
            Write-Host "Warning: Driftify is built for VISE 1.2.x, found VISE $v in $target." -ForegroundColor Yellow
        }
    } catch { }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $target ("_driftify_backup_" + $stamp)
$backupUsed = $false
$copied = 0
$backed = 0
$removed = 0

function Backup-Existing {
    param([string]$RelPath)
    $dst = Join-Path $target $RelPath
    if (Test-Path $dst) {
        $bak = Join-Path $backup $RelPath
        $bakDir = Split-Path $bak -Parent
        if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
        Copy-Item $dst $bak -Force
        $script:backupUsed = $true
        $script:backed++
    }
}

# Older Driftify installs used flat files (scripts\driftify.luau + mods\modshop\driftify.modshop.json).
# Move those to the backup so only packages\driftify\ loads. Saved tiers in
# scripts\.data\driftify.json are kept (same storage id).
foreach ($rel in @('scripts\driftify.luau', 'mods\modshop\driftify.modshop.json')) {
    $old = Join-Path $target $rel
    if (Test-Path $old) {
        Backup-Existing $rel
        Remove-Item $old -Force
        $removed++
    }
}

# Copy ONLY the Driftify package (no VISE core, plugins, profiles, ui_kit or config).
Get-ChildItem -Path $src -Recurse -File | ForEach-Object {
    $relInPkg = $_.FullName.Substring($src.Length).TrimStart('\')
    $rel = Join-Path 'packages\driftify' $relInPkg
    $dst = Join-Path $target $rel
    $dstDir = Split-Path $dst -Parent
    if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
    Backup-Existing $rel
    Copy-Item $_.FullName $dst -Force
    $copied++
}

Write-Host ""
Write-Host "Driftify installed into: $target\packages\driftify" -ForegroundColor Green
Write-Host "Files copied: $copied   Previous files backed up: $backed   Legacy flat files moved: $removed"
if ($backupUsed) { Write-Host "Backup folder: $backup" }
Write-Host "VISE itself was not modified (existing VISE 1.2.x install is used)."
Write-Host ""
Write-Host "Start GTA VI through Vodka Continued / VISE, wait for VISE to load, then press F5 to open Driftify."
Write-Host "(Insert opens the main VISE menu. Gamepad: LB + D-Pad Right opens Driftify.)"
