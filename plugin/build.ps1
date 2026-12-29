# Builds driftify-core.asi (x64) against the bundled VISE public C ABI header.
#   powershell -ExecutionPolicy Bypass -File plugin\build.ps1
# Outputs:
#   plugin\bin\driftify-core.asi
#   dist\driftify-core.asi
#   mod\packages\driftify\plugins\driftify-core.asi
param(
    [string]$SdkInclude = '',
    [string]$VcVars = ''
)
$ErrorActionPreference = 'Stop'

$pluginDir = $PSScriptRoot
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
$asi = Join-Path $binDir 'driftify-core.asi'
$obj = Join-Path $binDir 'driftify_core.obj'
$cmd = 'call "' + $vc + '" >nul && cd /d "' + $pluginDir + '" && cl /nologo /O2 /std:c++17 /EHsc /MT /W3 /D_CRT_SECURE_NO_WARNINGS /I "' + $SdkInclude + '" /LD driftify_core.cpp /Fe:"' + $asi + '" /Fo:"' + $obj + '" /link /NOLOGO'
cmd /c $cmd
if ($LASTEXITCODE -ne 0) { throw "cl failed: $LASTEXITCODE" }

$distDir = Join-Path $sourceRoot 'dist'
New-Item -ItemType Directory -Force -Path $distDir | Out-Null
Copy-Item $asi (Join-Path $distDir 'driftify-core.asi') -Force
$pkgPlugins = Join-Path $sourceRoot 'mod\packages\driftify\plugins'
New-Item -ItemType Directory -Force -Path $pkgPlugins | Out-Null
Copy-Item $asi (Join-Path $pkgPlugins 'driftify-core.asi') -Force
Get-Item $asi | Select-Object FullName, Length, LastWriteTime
