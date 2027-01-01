# Install-Driftify.ps1 - installs ONLY the Driftify mod package into VISE.
#
# NOTE: VISE must already be installed in the folder you choose. The selected
# folder must be a VISE root: it contains vise_core.dll and
# plugins\vise-luau.asi. Driftify never installs, bundles or replaces VISE.
#
# One installer for every VISE 1.2.x install it can find (the VISE root is the
# folder that holds vise_core.dll, plugins\ and scripts\):
#   * Vodka Continued        : %LOCALAPPDATA%\vodka-continued
#   * LMB / LarpMoreBetter v0.9.x : %LOCALAPPDATA%\larp-more-better        (VISE root moved to the LMB folder)
#   * LMB / LarpMoreBetter v0.8.x : %LOCALAPPDATA%\larp-more-better\bin    (older LMB layout)
# The package always goes to <VISE root>\packages\driftify\.
#
# Interactive use shows the detected runners and lets you choose one target,
# pick another folder for an unrecognized runner ("Find another folder..."),
# install to all detected runners, or quit. If no runner is detected it goes
# straight to the Find Folder prompt.
#
# Usage: right-click > Run with PowerShell, or run Install-Driftify.bat
# Optional switches:
#   -TargetDir "C:\path\to\vise-root"  install only into this VISE root (the folder with vise_core.dll); skips the menu
#   -All                               install into every detected runner without the menu
#   -NoVodka                           skip the Vodka Continued install
#   -NoLmb                             skip the LMB install
#   -Force                             install even if the VISE version is not 1.2.x
param(
    [string]$TargetDir = '',
    [switch]$All,
    [switch]$NoVodka,
    [switch]$NoLmb,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host " Driftify Installer" -ForegroundColor Cyan
Write-Host " NOTE: VISE must already be installed in the folder you choose." -ForegroundColor Yellow
Write-Host "       The folder needs vise_core.dll and plugins\vise-luau.asi." -ForegroundColor Yellow
Write-Host "       Driftify only adds packages\driftify\ and does not install VISE." -ForegroundColor Yellow
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$src = Join-Path $PSScriptRoot 'files\packages\driftify'
if (-not (Test-Path -LiteralPath $src)) {
    Write-Host "Driftify package payload missing: $src" -ForegroundColor Red
    exit 1
}

function Get-ViseVersion {
    param([string]$Root)
    $bundle = Join-Path $Root 'vise-bundle.json'
    if (Test-Path -LiteralPath $bundle) {
        try { return [string](Get-Content -LiteralPath $bundle -Raw | ConvertFrom-Json).version } catch { }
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

function Get-MissingViseFiles {
    param([string]$Root)
    $missing = @()
    foreach ($rel in @('vise_core.dll', 'plugins\vise-luau.asi')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel) -PathType Leaf)) { $missing += $rel }
    }
    return $missing
}

function Test-ViseRoot {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { return $false }
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return $false }
    return ((Get-MissingViseFiles $Root).Count -eq 0)
}

function Resolve-ViseRoot {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [pscustomobject]@{ Root = ''; Missing = @('no folder selected'); Checked = '' }
    }
    $raw = $Path.Trim().Trim('"')
    $full = ''
    try { $full = [System.IO.Path]::GetFullPath($raw) } catch {
        return [pscustomobject]@{ Root = ''; Missing = @('invalid folder path'); Checked = $raw }
    }
    if (-not (Test-Path -LiteralPath $full -PathType Container)) {
        return [pscustomobject]@{ Root = ''; Missing = @('folder not found'); Checked = $full }
    }
    # Accept the exact VISE root, or a runner folder whose VISE root is a
    # direct subfolder (for example <runner>\bin).
    $tries = New-Object System.Collections.Generic.List[string]
    $tries.Add($full)
    Get-ChildItem -LiteralPath $full -Directory -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object {
        $tries.Add($_.FullName)
    }
    foreach ($candidate in $tries) {
        if (Test-ViseRoot $candidate) {
            return [pscustomobject]@{ Root = $candidate; Missing = @(); Checked = $full }
        }
    }
    return [pscustomobject]@{ Root = ''; Missing = (Get-MissingViseFiles $full); Checked = $full }
}

function Get-TargetName {
    param([string]$Root)
    $leaf = Split-Path $Root -Leaf
    $parent = Split-Path $Root -Parent
    $parentLeaf = Split-Path $parent -Leaf
    if ($leaf -ieq 'bin' -and $parentLeaf -match 'larp') { return 'LMB (LarpMoreBetter, legacy bin)' }
    if ($leaf -match 'larp') { return 'LMB (LarpMoreBetter)' }
    if ($leaf -match 'vodka') { return 'Vodka Continued' }
    return ('Custom VISE folder (' + $leaf + ')')
}

function Get-DetectedTargets {
    $found = @()
    $seen = @{}
    $raw = @()
    if (-not $NoVodka) {
        $raw += @{ Name = 'Vodka Continued'; Path = (Join-Path $env:LOCALAPPDATA 'vodka-continued') }
    }
    if (-not $NoLmb) {
        # LMB v0.9.x: VISE root is the LMB folder itself. Older LMB: VISE root is bin\.
        $raw += @{ Name = 'LMB (LarpMoreBetter)'; Path = (Join-Path $env:LOCALAPPDATA 'larp-more-better') }
        $raw += @{ Name = 'LMB (LarpMoreBetter, legacy bin)'; Path = (Join-Path $env:LOCALAPPDATA 'larp-more-better\bin') }
    }
    foreach ($entry in $raw) {
        $resolved = Resolve-ViseRoot $entry.Path
        $root = $resolved.Root
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        $key = $root.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $name = $entry.Name
        if ($entry.Path -match 'larp-more-better$' -and $root -match '\\bin$') {
            $name = 'LMB (LarpMoreBetter, legacy bin)'
        }
        $ver = Get-ViseVersion $root
        $shown = if ($ver -ne '') { $ver } else { 'unknown' }
        $found += [pscustomobject]@{
            Name = $name
            Root = $root
            Version = $ver
            VersionShown = $shown
            Supported = (Test-Vise12 $ver)
        }
    }
    return $found
}

function Select-FolderInteractive {
    $selected = ''
    $dialogWorked = $false
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = "Select the runner folder that has VISE installed (contains vise_core.dll and plugins\vise-luau.asi)"
        $dlg.ShowNewFolderButton = $false
        $result = $dlg.ShowDialog()
        $dialogWorked = $true
        if ($result -eq [System.Windows.Forms.DialogResult]::OK) {
            $selected = $dlg.SelectedPath
        }
    } catch {
        $dialogWorked = $false
    }
    if (-not $dialogWorked) {
        Write-Host "Folder picker unavailable - enter the path manually." -ForegroundColor Yellow
        $typed = Read-Host "VISE folder path (or press Enter to cancel)"
        if ($null -ne $typed -and $typed.Trim() -ne '') { $selected = $typed.Trim() }
    }
    return $selected
}

function Show-NoRootHelp {
    param($Resolved)
    Write-Host "That folder is not a VISE root." -ForegroundColor Red
    if ($Resolved.Checked -ne '') { Write-Host ("Checked: " + $Resolved.Checked) }
    if ($Resolved.Missing -and $Resolved.Missing.Count -gt 0) {
        Write-Host ("Missing: " + ($Resolved.Missing -join ', ')) -ForegroundColor Yellow
    }
    Write-Host "VISE must already be installed in the folder: it needs vise_core.dll and plugins\vise-luau.asi." -ForegroundColor Yellow
    Write-Host "If you selected a runner folder, its direct subfolders (for example bin\) were checked too." -ForegroundColor DarkGray
}

function Confirm-TargetVersion {
    param([string]$Root, [string]$Name, [bool]$AllowPrompt)
    $ver = Get-ViseVersion $Root
    $shown = if ($ver -ne '') { $ver } else { 'unknown' }
    if (Test-Vise12 $ver) {
        if ($ver -ne '') { Write-Host ("VISE " + $ver + " detected in " + $Name + ".") -ForegroundColor Green }
        return $true
    }
    Write-Host ("VISE " + $shown + " found in " + $Name + " - Driftify needs VISE 1.2.x here.") -ForegroundColor Yellow
    if ($Force) {
        Write-Host ("Warning: VISE " + $shown + " is not 1.2.x - installing anyway (-Force).") -ForegroundColor Yellow
        return $true
    }
    Write-Host ("Update VISE to 1.2.x in this folder (for LMB: Install-VISE.cmd /install `"" + $Root + "`"), then run this installer again.") -ForegroundColor Yellow
    if ($AllowPrompt) {
        $answer = Read-Host "Install anyway? [y/N]"
        return ($answer -match '^(?i:y|yes)$')
    }
    return $false
}

function Install-Package {
    param([string]$Target, [string]$Name, [bool]$AllowPrompt)
    if (-not (Confirm-TargetVersion -Root $Target -Name $Name -AllowPrompt $AllowPrompt)) {
        return $false
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backup = Join-Path $Target ("_driftify_backup_" + $stamp)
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
        $old = Join-Path $Target $rel
        if (Test-Path -LiteralPath $old) {
            $bak = Join-Path $backup $rel
            $bakDir = Split-Path $bak -Parent
            if (-not (Test-Path -LiteralPath $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
            Copy-Item -LiteralPath $old -Destination $bak -Recurse -Force
            $backupUsed = $true
            $backed++
            Remove-Item -LiteralPath $old -Recurse -Force
            $removed++
        }
    }
    $strayManifest = Join-Path $Target 'vise.mod.json'
    if ((Test-Path -LiteralPath $strayManifest -PathType Leaf) -and ((Get-Content -LiteralPath $strayManifest -Raw) -match '"id"\s*:\s*"driftify"')) {
        Copy-Item -LiteralPath $strayManifest -Destination (Join-Path $backup 'vise.mod.json') -Force
        $backupUsed = $true
        $backed++
        Remove-Item -LiteralPath $strayManifest -Force
        $removed++
    }

    # Copy ONLY the Driftify package (no VISE core, plugins, profiles, ui_kit or config).
    Get-ChildItem -LiteralPath $src -Recurse -File | ForEach-Object {
        $relInPkg = $_.FullName.Substring($src.Length).TrimStart('\')
        $rel = Join-Path 'packages\driftify' $relInPkg
        $dst = Join-Path $Target $rel
        $dstDir = Split-Path $dst -Parent
        if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Force -Path $dstDir | Out-Null }
        if (Test-Path -LiteralPath $dst) {
            $bak = Join-Path $backup $rel
            $bakDir = Split-Path $bak -Parent
            if (-not (Test-Path -LiteralPath $bakDir)) { New-Item -ItemType Directory -Force -Path $bakDir | Out-Null }
            Copy-Item -LiteralPath $dst -Destination $bak -Force
            $backupUsed = $true
            $backed++
        }
        Copy-Item -LiteralPath $_.FullName -Destination $dst -Force
        $copied++
    }

    Write-Host ""
    Write-Host ("Installed Driftify into: " + (Join-Path $Target 'packages\driftify')) -ForegroundColor Green
    Write-Host ("Target: " + $Name + "  (" + $Target + ")")
    Write-Host ("Files copied: " + $copied + "   Previous files backed up: " + $backed + "   Legacy flat files moved: " + $removed)
    if ($backupUsed) { Write-Host ("Backup folder: " + $backup) }
    return $true
}

function Show-FinalNotes {
    Write-Host ""
    Write-Host "VISE itself was not modified (existing VISE 1.2.x install is used)." -ForegroundColor Green
    Write-Host "Start the game through Vodka Continued or the LMB launcher (larp-launcher.exe), wait for VISE to load, then press F5 to open Driftify."
    Write-Host "(Insert opens the main VISE menu. Gamepad: LB + D-Pad Right opens Driftify.)"
}

function Show-Menu {
    param($Targets)
    Write-Host ""
    Write-Host "Detected runners:" -ForegroundColor Cyan
    if ($Targets.Count -eq 0) {
        Write-Host "  (no VISE install found in the known Vodka / LMB folders)" -ForegroundColor DarkGray
    } else {
        for ($i = 0; $i -lt $Targets.Count; $i++) {
            $t = $Targets[$i]
            $flag = if ($t.Supported) { '' } else { '  [!] needs VISE 1.2.x' }
            Write-Host ("  [{0}] {1}  -  {2}  (VISE {3}){4}" -f ($i + 1), $t.Name, $t.Root, $t.VersionShown, $flag)
        }
    }
    Write-Host ""
    Write-Host "  [F] Find another folder...  (for an unrecognized runner; VISE must be in it)" -ForegroundColor Yellow
    Write-Host "  [A] Install to all detected runners"
    Write-Host "  [Q] Quit"
    Write-Host ""
}

# ---------------------------------------------------------------------------
# Non-interactive paths: -TargetDir or -All
# ---------------------------------------------------------------------------
if ($TargetDir -ne '') {
    if ($All) {
        Write-Host "-TargetDir and -All cannot be used together." -ForegroundColor Red
        exit 1
    }
    if (-not (Test-Path -LiteralPath $TargetDir)) {
        Write-Host "Target folder not found: $TargetDir" -ForegroundColor Red
        exit 1
    }
    $resolved = Resolve-ViseRoot $TargetDir
    if ([string]::IsNullOrWhiteSpace($resolved.Root)) {
        Write-Host ""
        Show-NoRootHelp $resolved
        exit 1
    }
    $targetName = Get-TargetName $resolved.Root
    Write-Host ("Using target: " + $targetName + "  :  " + $resolved.Root)
    if (Install-Package -Target $resolved.Root -Name $targetName -AllowPrompt $false) {
        Show-FinalNotes
        exit 0
    }
    Write-Host ""
    Write-Host "Driftify was not installed." -ForegroundColor Red
    exit 1
}

if ($All) {
    $targets = @(Get-DetectedTargets)
    $anyInstalled = $false
    if ($targets.Count -eq 0) {
        Write-Host "No VISE install was found in the known runner folders." -ForegroundColor Yellow
        Write-Host ("Checked: " + (Join-Path $env:LOCALAPPDATA 'vodka-continued') + " ; " + (Join-Path $env:LOCALAPPDATA 'larp-more-better') + " ; " + (Join-Path $env:LOCALAPPDATA 'larp-more-better\bin')) -ForegroundColor DarkGray
        Write-Host "Use Install-Driftify.bat interactively and choose [F] Find another folder, or pass -TargetDir <vise-root>." -ForegroundColor Yellow
        exit 1
    }
    foreach ($t in $targets) {
        Write-Host ""
        Write-Host ("=== " + $t.Name + "  :  " + $t.Root)
        if (Install-Package -Target $t.Root -Name $t.Name -AllowPrompt $false) { $anyInstalled = $true }
    }
    if (-not $anyInstalled) {
        Write-Host ""
        Write-Host "Driftify was not installed." -ForegroundColor Red
        exit 1
    }
    Show-FinalNotes
    exit 0
}

# ---------------------------------------------------------------------------
# Interactive menu
# ---------------------------------------------------------------------------
$targets = @(Get-DetectedTargets)
if ($targets.Count -eq 0) {
    Write-Host "No VISE install was detected in the known runner folders:" -ForegroundColor Yellow
    if (-not $NoVodka) { Write-Host ("  Vodka Continued: " + (Join-Path $env:LOCALAPPDATA 'vodka-continued')) -ForegroundColor DarkGray }
    if (-not $NoLmb) {
        Write-Host ("  LMB (LarpMoreBetter): " + (Join-Path $env:LOCALAPPDATA 'larp-more-better')) -ForegroundColor DarkGray
        Write-Host ("  LMB (legacy bin): " + (Join-Path $env:LOCALAPPDATA 'larp-more-better\bin')) -ForegroundColor DarkGray
    }
    Write-Host "Choose [F] Find another folder to select your runner's VISE folder." -ForegroundColor Yellow
}

while ($true) {
    Show-Menu $targets
    $choice = Read-Host "Choose a target"
    if ($null -eq $choice) {
        Write-Host "No input - cancelled." -ForegroundColor Yellow
        exit 1
    }
    $c = $choice.Trim()
    if ($c -match '^\d+$') {
        $idx = [int]$c
        if ($idx -lt 1 -or $idx -gt $targets.Count) {
            Write-Host "Invalid target number." -ForegroundColor Yellow
            continue
        }
        $t = $targets[$idx - 1]
        Write-Host ""
        Write-Host ("=== " + $t.Name + "  :  " + $t.Root)
        if (Install-Package -Target $t.Root -Name $t.Name -AllowPrompt $true) {
            Show-FinalNotes
            exit 0
        }
        Write-Host "Not installed into that target." -ForegroundColor Yellow
        continue
    }
    if ($c -ieq 'f') {
        $picked = Select-FolderInteractive
        if ([string]::IsNullOrWhiteSpace($picked)) {
            Write-Host "No folder selected." -ForegroundColor Yellow
            continue
        }
        $resolved = Resolve-ViseRoot $picked
        if ([string]::IsNullOrWhiteSpace($resolved.Root)) {
            Show-NoRootHelp $resolved
            continue
        }
        $targetName = Get-TargetName $resolved.Root
        Write-Host ""
        Write-Host ("Selected: " + $targetName + "  :  " + $resolved.Root)
        if (Install-Package -Target $resolved.Root -Name $targetName -AllowPrompt $true) {
            Show-FinalNotes
            exit 0
        }
        Write-Host "Not installed into that target." -ForegroundColor Yellow
        continue
    }
    if ($c -ieq 'a') {
        if ($targets.Count -eq 0) {
            Write-Host "No detected runners to install into. Use [F] Find another folder." -ForegroundColor Yellow
            continue
        }
        $anyInstalled = $false
        foreach ($t in $targets) {
            Write-Host ""
            Write-Host ("=== " + $t.Name + "  :  " + $t.Root)
            if (Install-Package -Target $t.Root -Name $t.Name -AllowPrompt $false) { $anyInstalled = $true }
        }
        if ($anyInstalled) {
            Show-FinalNotes
            exit 0
        }
        Write-Host "Driftify was not installed." -ForegroundColor Red
        continue
    }
    if ($c -ieq 'q') {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
    Write-Host "Invalid choice. Enter a target number, F, A or Q." -ForegroundColor Yellow
}
