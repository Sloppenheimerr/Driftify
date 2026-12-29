# Builds and runs the offline plugin test (fake VISE host + fake 1.0.2.1 image
# memory). If -ViseCoreInclude points at a VISE source tree's core\include
# folder, also validates the package manifest with VISE's own mod_package.hpp.
#   powershell -ExecutionPolicy Bypass -File plugin\test\run_tests.ps1
param(
    [string]$VcVars = '',
    [string]$SdkInclude = '',
    [string]$ViseCoreInclude = ''
)
$ErrorActionPreference = 'Stop'

$testDir = $PSScriptRoot
$pluginDir = Split-Path -Parent $testDir
$sourceRoot = Split-Path -Parent $pluginDir

function Find-VcVars([string]$explicit) {
    if ($explicit -and (Test-Path $explicit)) { return $explicit }
    $candidates = @()
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $vsPath = & $vswhere -latest -products * -property installationPath 2>$null
        if ($vsPath) { $candidates += (Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat') }
    }
    $candidates += @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    return ''
}

if (-not $SdkInclude) { $SdkInclude = Join-Path $sourceRoot 'third_party\vise\include' }
$SdkInclude = (Resolve-Path $SdkInclude).Path
$vc = Find-VcVars $VcVars
if (-not $vc) { throw 'vcvars64.bat not found; install VS Build Tools or pass -VcVars <path>' }

$binDir = Join-Path $pluginDir 'bin'
New-Item -ItemType Directory -Force -Path $binDir | Out-Null
$asi = Join-Path $sourceRoot 'dist\driftify-core.asi'
if (-not (Test-Path $asi)) {
    & (Join-Path $pluginDir 'build.ps1') -SdkInclude $SdkInclude -VcVars $vc
    if ($LASTEXITCODE -ne 0) { throw 'plugin build failed' }
}

# 1. driftify-core plugin test
$testExe = Join-Path $binDir 'driftify_core_test.exe'
$cmd = 'call "' + $vc + '" >nul && cd /d "' + $testDir + '" && cl /nologo /O2 /std:c++17 /EHsc /MT /W3 /D_CRT_SECURE_NO_WARNINGS /I "' + $SdkInclude + '" driftify_core_test.cpp /Fe:"' + $testExe + '" /Fo:"' + (Join-Path $binDir 'driftify_core_test.obj') + '"'
cmd /c $cmd
if ($LASTEXITCODE -ne 0) { throw "plugin test build failed: $LASTEXITCODE" }
& $testExe $asi
if ($LASTEXITCODE -ne 0) { throw "plugin test failed: $LASTEXITCODE" }

# 2. optional: package manifest check with VISE's mod_package.hpp
if ($ViseCoreInclude -and (Test-Path (Join-Path $ViseCoreInclude 'vise\mod_package.hpp'))) {
    $valExe = Join-Path $binDir 'validate_package.exe'
    $cmd = 'call "' + $vc + '" >nul && cd /d "' + $testDir + '" && cl /nologo /O2 /std:c++20 /EHsc /MT /W3 /D_CRT_SECURE_NO_WARNINGS /I "' + $ViseCoreInclude + '" validate_package.cpp /Fe:"' + $valExe + '" /Fo:"' + (Join-Path $binDir 'validate_package.obj') + '"'
    cmd /c $cmd
    if ($LASTEXITCODE -ne 0) { throw "package validator build failed: $LASTEXITCODE" }
    & $valExe (Join-Path $sourceRoot 'mod\packages')
    if ($LASTEXITCODE -ne 0) { throw "package validation failed: $LASTEXITCODE" }
} else {
    Write-Host 'Skipping package validator (pass -ViseCoreInclude <VISE source core\include> to enable).'
}
