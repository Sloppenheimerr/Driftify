# Install-Driftify.ps1 — copies the Driftify mod payload into Vodka Continued's VISE folder.
# Usage: right-click > Run with PowerShell, or run Install-Driftify.bat
$ErrorActionPreference = 'Stop'

$target = Join-Path $env:LOCALAPPDATA 'vodka-continued'
$src = Join-Path $PSScriptRoot 'files'

if (-not (Test-Path $target)) {
    Write-Host ""
    Write-Host "Vodka Continued folder not found:" -ForegroundColor Red
    Write-Host "  $target"
    Write-Host ""
    Write-Host "Install and run Vodka Continued (GTA VI 1.0.2.1) once first, then run this installer again."
    exit 1
}
if (-not (Test-Path $src)) {
    Write-Host "Payload folder missing: $src" -ForegroundColor Red
    exit 1
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $target ("_driftify_backup_" + $stamp)
$copied = 0
$backed = 0
$removed = 0

# Older Driftify installs used flat files (scripts\driftify.luau + mods\modshop\driftify.modshop.json).
# The mod now lives in packages\driftify\; move the old flat copies into the
# backup so they cannot load a second time next to the package. Saved tiers in
# scripts\.data\driftify.json are kept (same storage id).
$legacy = @('scripts\driftify.luau', 'mods\modshop\driftify.modshop.json')
foreach ($rel in $legacy) {
    $old = Join-Path $target $rel
    if (Test-Path $old) {
        $bak = Join-Path $backup $rel
        $bakDir = Split-Path $bak -Parent
        if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
        Copy-Item $old $bak -Force
        Remove-Item $old -Force
        $removed++
    }
}

Get-ChildItem -Path $src -Recurse -File | ForEach-Object {
    $rel = $_.FullName.Substring($src.Length).TrimStart('\')
    $dst = Join-Path $target $rel
    $dstDir = Split-Path $dst -Parent
    if (-not (Test-Path $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
    if (Test-Path $dst) {
        $bak = Join-Path $backup $rel
        $bakDir = Split-Path $bak -Parent
        if (-not (Test-Path $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
        Copy-Item $dst $bak -Force
        $backed++
    }
    Copy-Item $_.FullName $dst -Force
    $copied++
}

Write-Host ""
Write-Host "Driftify installed into: $target" -ForegroundColor Green
Write-Host "Files copied: $copied   Previous files backed up: $backed   Legacy flat files moved to backup: $removed"
if ($backed -gt 0 -or $removed -gt 0) { Write-Host "Backup folder: $backup" }
Write-Host ""
Write-Host "Start GTA VI through Vodka Continued, wait for the VISE overlay, then press F5 to open Driftify."
Write-Host "(Insert opens the main VISE menu. Gamepad: LB + D-Pad Right opens Driftify.)"
