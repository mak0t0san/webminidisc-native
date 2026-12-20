#Requires -Version 5.1
<#
.SYNOPSIS
    Fetch/build the vendored native audio binaries for webminidisc-native.
    Reproduces everything under third_party/*/win/ (see third_party/BINARIES.md).

.DESCRIPTION
    Idempotent: each artifact is skipped when its output file already exists.
    Intended for Windows x64 CI (MSVC via Visual Studio Dev Shell).

    - ffmpeg        static win64 build (gyan.dev release-essentials; BtbN fallback)
                    -> third_party/ffmpeg/win/ffmpeg.exe + LICENSE.txt
    - atracdenc     dcherednik/atracdenc (submodule) + CMake/MSVC, Media Foundation
                    PCM backend -> third_party/atracdenc/win/atracdenc.exe
    - atrac3os      Sony Windows encoder sidecar psp_at3tool.exe + msvcr71.dll
                    (from ATRACTool-Reloaded portable zip) + native MSVC shim
                    third_party/atrac3os/src/atrac3os_win.c -> third_party/atrac3os/win/atrac3os.exe
    - keystone      keystone-engine/keystone (submodule, tag 0.9.2, ARM-only
                    LLVM backend) static lib + ksasm CLI sidecar
                    third_party/keystone/ksasm.c -> third_party/keystone/win/ksasm.exe

.PARAMETER VsDevShell
    Path to Launch-VsDevShell.ps1. Defaults to VS 18 Community; falls back to
    vswhere lookup when the default is missing.

.EXAMPLE
    pwsh -NoProfile -File tool/fetch_binaries.ps1
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$VsDevShell,
    [string]$WorkDir = (Join-Path $env:TEMP 'webminidisc-native-binaries')
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Pinned sources (see third_party/BINARIES.md)
$FfmpegGyanUrl  = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
$FfmpegBtbnUrl  = 'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip'
$AtracdencUrl   = 'https://github.com/dcherednik/atracdenc.git'
$Atrac3osZipUrl = 'https://github.com/XyLe-GBP/ATRACTool-Reloaded/releases/download/v1.53.2620.913/ATRACTool-Rel-Portable.zip'
$KeystoneUrl    = 'https://github.com/keystone-engine/keystone.git'
$KeystoneTag    = '0.9.2'

function Resolve-VsDevShell {
    param([string]$Explicit)
    if ($Explicit -and (Test-Path $Explicit)) { return $Explicit }
    $default = 'C:\Program Files\Microsoft Visual Studio\18\Community\Common7\Tools\Launch-VsDevShell.ps1'
    if (Test-Path $default) { return $default }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $installs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        foreach ($i in $installs) {
            $c = Join-Path $i 'Common7\Tools\Launch-VsDevShell.ps1'
            if (Test-Path $c) { return $c }
        }
    }
    throw 'Launch-VsDevShell.ps1 not found (pass -VsDevShell)'
}

function Get-CMake {
    param([string]$VsInstall)
    $bundled = Join-Path $VsInstall 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
    if (Test-Path $bundled) { return $bundled }
    $cmd = Get-Command cmake -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw 'cmake not found'
}

# keystone's llvm-build (LLVMBuild.cmake generation) needs a Python 2.7+
# interpreter at configure time (py3-compatible on the paths used).
function Resolve-Python {
    foreach ($name in 'python3', 'python') {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    # Windows Store "App Execution Alias" (0-byte stub that runs on launch)
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\python3.exe'
    if (Test-Path $alias) { return $alias }
    $store = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'Programs\Python') -Filter python.exe -Recurse -Depth 1 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($store) { return $store.FullName }
    throw 'python (2.7+/3.x) not found'
}

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

# ---------------------------------------------------------------- ffmpeg ----
$ffmpegWin = Join-Path $RepoRoot 'third_party\ffmpeg\win'
$ffmpegExe = Join-Path $ffmpegWin 'ffmpeg.exe'
if (Test-Path $ffmpegExe) {
    Write-Host "[ffmpeg] present — skip"
} else {
    Write-Host '[ffmpeg] downloading static win64 build'
    $zip = Join-Path $WorkDir 'ffmpeg.zip'
    if (-not (Test-Path $zip)) {
        try { Invoke-WebRequest -Uri $FfmpegGyanUrl -OutFile $zip }
        catch {
            Remove-Item $zip -ErrorAction SilentlyContinue
            Invoke-WebRequest -Uri $FfmpegBtbnUrl -OutFile $zip
        }
    }
    $ex = Join-Path $WorkDir 'ffmpeg-extract'
    if (-not (Test-Path (Join-Path $ex 'bin'))) {
        if (Test-Path $ex) { Remove-Item $ex -Recurse -Force }
        Expand-Archive -Path $zip -DestinationPath $ex -Force
    }
    $bin = Get-ChildItem $ex -Recurse -Filter 'ffmpeg.exe' | Select-Object -First 1
    if (-not $bin) { throw 'ffmpeg.exe not found in archive' }
    New-Item -ItemType Directory -Force -Path $ffmpegWin | Out-Null
    Copy-Item $bin.FullName $ffmpegExe -Force
    $lic = Get-ChildItem $ex -Recurse -File | Where-Object { $_.Name -match '^(LICENSE|NOTICE|COPYING)' } | Select-Object -First 1
    if ($lic) { Copy-Item $lic.FullName (Join-Path $ffmpegWin 'LICENSE.txt') -Force }
    Write-Host ("[ffmpeg] {0} bytes" -f (Get-Item $ffmpegExe).Length)
}

# ------------------------------------------------------------- atracdenc ----
$adSrc = Join-Path $RepoRoot 'third_party\atracdenc\src'
$adWin = Join-Path $RepoRoot 'third_party\atracdenc\win'
$adExe = Join-Path $adWin 'atracdenc.exe'
if (Test-Path $adExe) {
    Write-Host '[atracdenc] present — skip'
} else {
    if (-not (Test-Path (Join-Path $adSrc '.git'))) {
        Write-Host '[atracdenc] cloning + submodules'
        git clone $AtracdencUrl $adSrc
        if ($LASTEXITCODE -ne 0) { throw 'atracdenc clone failed' }
        git -C $adSrc submodule update --init --recursive
        if ($LASTEXITCODE -ne 0) { throw 'atracdenc submodule update failed' }
    }
    $vsShell = Resolve-VsDevShell -Explicit $VsDevShell
    & $vsShell -Arch amd64 -SkipAutomaticLocation
    $vsInstall = Split-Path (Split-Path (Split-Path $vsShell))
    $cmake = Get-CMake -VsInstall $vsInstall
    $genHelp = & $cmake --help
    $gen = if ($genHelp -match 'Visual Studio 18') { 'Visual Studio 18 2026' }
           elseif ($genHelp -match 'Visual Studio 17') { 'Visual Studio 17 2022' }
           else { throw 'no Visual Studio CMake generator found' }
    Write-Host "[atracdenc] cmake -G `"$gen`" -A x64 (Media Foundation backend)"
    $adBuild = Join-Path $RepoRoot 'third_party\atracdenc\build'
    & $cmake -S $adSrc -B $adBuild -G $gen -A x64 -DATRACDENC_PCM_IO_BACKEND=mediafoundation
    if ($LASTEXITCODE -ne 0) { throw 'atracdenc configure failed' }
    & $cmake --build $adBuild --config Release
    if ($LASTEXITCODE -ne 0) { throw 'atracdenc build failed' }
    $built = Join-Path $adBuild 'src\Release\atracdenc.exe'
    if (-not (Test-Path $built)) { throw "atracdenc.exe not found at $built" }
    New-Item -ItemType Directory -Force -Path $adWin | Out-Null
    Copy-Item $built $adExe -Force
    Write-Host ("[atracdenc] {0} bytes" -f (Get-Item $adExe).Length)
}

# -------------------------------------------------------------- atrac3os ----
$a3Src = Join-Path $RepoRoot 'third_party\atrac3os\src'
$a3Win = Join-Path $RepoRoot 'third_party\atrac3os\win'
$a3Exe = Join-Path $a3Win 'atrac3os.exe'
$sidecar = Join-Path $a3Win 'psp_at3tool.exe'
$msvcr71 = Join-Path $a3Win 'msvcr71.dll'
if ((Test-Path $a3Exe) -and (Test-Path $sidecar) -and (Test-Path $msvcr71)) {
    Write-Host '[atrac3os] present — skip'
} else {
    if (-not (Test-Path $sidecar) -or -not (Test-Path $msvcr71)) {
        Write-Host '[atrac3os] fetching Sony Windows encoder sidecar (ATRACTool-Reloaded portable)'
        $zip = Join-Path $WorkDir 'atrac3tool-portable.zip'
        if (-not (Test-Path $zip)) { Invoke-WebRequest -Uri $Atrac3osZipUrl -OutFile $zip }
        $ex = Join-Path $WorkDir 'atrac3tool-extract'
        if (-not (Test-Path (Join-Path $ex 'release-portable\res\psp_at3tool.exe'))) {
            if (Test-Path $ex) { Remove-Item $ex -Recurse -Force }
            Expand-Archive -Path $zip -DestinationPath $ex -Force
        }
        New-Item -ItemType Directory -Force -Path $a3Win | Out-Null
        Copy-Item (Join-Path $ex 'release-portable\res\psp_at3tool.exe') $sidecar -Force
        Copy-Item (Join-Path $ex 'release-portable\res\msvcr71.dll') $msvcr71 -Force
    }
    if (-not (Test-Path $a3Exe)) {
        Write-Host '[atrac3os] building native shim (MSVC)'
        $vsShell = Resolve-VsDevShell -Explicit $VsDevShell
        & $vsShell -Arch amd64 -SkipAutomaticLocation
        Push-Location $a3Src
        try {
            & cl /nologo /O2 /W3 /MT /std:c11 /D_CRT_SECURE_NO_WARNINGS "/Fe:$a3Exe" 'atrac3os_win.c'
            if ($LASTEXITCODE -ne 0) { throw 'atrac3os shim build failed' }
            Remove-Item (Join-Path $a3Src '*.obj') -ErrorAction SilentlyContinue
        } finally { Pop-Location }
    }
    Write-Host ("[atrac3os] {0} bytes (+ sidecar {1} bytes)" -f (Get-Item $a3Exe).Length, (Get-Item $sidecar).Length)
}

# ------------------------------------------------------------- keystone ----
$ksSrc = Join-Path $RepoRoot 'third_party\keystone\src'
$ksWin = Join-Path $RepoRoot 'third_party\keystone\win'
$ksExe = Join-Path $ksWin 'ksasm.exe'
if (Test-Path $ksExe) {
    Write-Host '[keystone] present — skip'
} else {
    if (-not (Test-Path (Join-Path $ksSrc '.git'))) {
        Write-Host "[keystone] cloning ($KeystoneTag)"
        git clone --depth 1 --branch $KeystoneTag $KeystoneUrl $ksSrc
        if ($LASTEXITCODE -ne 0) { throw 'keystone clone failed' }
    }
    # CMake 4 compat: CMP0051 OLD removed + pre-3.5 cmake_minimum_required
    # floors (idempotent).
    $ksPatch = Join-Path $RepoRoot 'third_party\keystone\patches\cmake4-compat.patch'
    & git -C $ksSrc apply --check --reverse $ksPatch 2>$null
    if ($LASTEXITCODE -ne 0) {
        Write-Host '[keystone] applying cmake4-compat patch'
        & git -C $ksSrc apply $ksPatch
        if ($LASTEXITCODE -ne 0) { throw 'keystone patch failed' }
    }
    $vsShell = Resolve-VsDevShell -Explicit $VsDevShell
    & $vsShell -Arch amd64 -SkipAutomaticLocation
    $vsInstall = Split-Path (Split-Path (Split-Path $vsShell))
    $cmake = Get-CMake -VsInstall $vsInstall
    $genHelp = & $cmake --help
    $gen = if ($genHelp -match 'Visual Studio 18') { 'Visual Studio 18 2026' }
           elseif ($genHelp -match 'Visual Studio 17') { 'Visual Studio 17 2022' }
           else { throw 'no Visual Studio CMake generator found' }
    # Keystone 0.9.2 is an all-LLVM build (LLVM 3.9 subset vendored under
    # src/llvm): ARM-only target set, python required for LLVMBuild.cmake
    # generation, and CMake 4 needs a policy floor for its 2.8.7-era
    # cmake_minimum_required calls.
    $python = Resolve-Python
    Write-Host "[keystone] cmake -G `"$gen`" -A x64 (ARM target only)"
    $ksBuild = Join-Path $RepoRoot 'third_party\keystone\build'
    # NOTE: quote every -D — pwsh splits unquoted `=3.5`-style tokens.
    & $cmake -S $ksSrc -B $ksBuild -G $gen -A x64 `
        "-DCMAKE_POLICY_VERSION_MINIMUM=3.5" `
        "-DPYTHON_EXECUTABLE=$python" `
        "-DLLVM_TARGETS_TO_BUILD=ARM" `
        "-DLLVM_NATIVE_ARCH=X86" `
        "-DBUILD_SHARED_LIBS=OFF"
    if ($LASTEXITCODE -ne 0) { throw 'keystone configure failed' }
    & $cmake --build $ksBuild --config Release --target keystone
    if ($LASTEXITCODE -ne 0) { throw 'keystone build failed' }
    $ksLib = Get-ChildItem $ksBuild -Recurse -Filter keystone.lib | Select-Object -First 1
    if (-not $ksLib) { throw "keystone.lib not found under $ksBuild" }
    Write-Host '[keystone] building ksasm sidecar (MSVC)'
    New-Item -ItemType Directory -Force -Path $ksWin | Out-Null
    Push-Location (Join-Path $RepoRoot 'third_party\keystone')
    try {
        # /link must be a separate switch (cl forwards everything after
        # "/link:" including the colon to the linker).
        & cl /nologo /O2 /W3 /MT /std:c11 /D_CRT_SECURE_NO_WARNINGS `
            /I 'src\include' "/Fe:$ksExe" 'ksasm.c' `
            /link $ksLib.FullName shell32.lib ws2_32.lib
        if ($LASTEXITCODE -ne 0) { throw 'ksasm build failed' }
        Remove-Item 'ksasm.obj', (Join-Path $ksWin 'ksasm.lib'),
            (Join-Path $ksWin 'ksasm.exp') -ErrorAction SilentlyContinue
    } finally { Pop-Location }
    Write-Host ("[keystone] ksasm.exe {0} bytes (lib {1} bytes)" -f (Get-Item $ksExe).Length, (Get-Item $ksLib.FullName).Length)
}

Write-Host 'Done.'