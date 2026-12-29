# Builds driftify-core.asi (x64) against the VISE public C ABI header (vise.h).
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$sdkInclude = 'C:\Users\peyto\AppData\Local\Temp\opencode\vise-src\letilav0-VISE-1efe489\sdk\include'
$vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
$outDir = Join-Path $root 'bin'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$cmd = 'call "' + $vcvars + '" >nul && cd /d "' + (Join-Path $root 'src') + '" && cl /nologo /O2 /std:c++17 /EHsc /MT /W3 /D_CRT_SECURE_NO_WARNINGS /I "' + $sdkInclude + '" /LD driftify_core.cpp /Fe:"' + (Join-Path $outDir 'driftify-core.asi') + '" /Fo:"' + (Join-Path $outDir 'driftify_core.obj') + '" /link /NOLOGO'
cmd /c $cmd
if ($LASTEXITCODE -ne 0) { throw "cl failed: $LASTEXITCODE" }
Get-Item (Join-Path $outDir 'driftify-core.asi') | Select-Object FullName, Length, LastWriteTime
