#requires -Version 7.0
# Run from any directory after preparing Flutter, the Python build venv,
# Visual Studio C++ Desktop tools and Inno Setup 6.3+.
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'Windows x64 is required. Run this script on the Windows build machine.'
}

function Find-InnoCompiler {
    $command = Get-Command ISCC.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    foreach ($base in @(
        "${env:ProgramFiles(x86)}", $env:ProgramFiles, "$env:LOCALAPPDATA\Programs"
    )) {
        $path = Join-Path $base 'Inno Setup 6\ISCC.exe'
        if (Test-Path -LiteralPath $path -PathType Leaf) { return $path }
    }
    throw 'Install Inno Setup 6.3 or newer and put ISCC.exe on PATH.'
}

function Find-Redistributable {
    # Use Microsoft's redistributable release files, never the developer
    # machine's System32 files or debug libraries.
    $vswhere = Join-Path "${env:ProgramFiles(x86)}" 'Microsoft Visual Studio\Installer\vswhere.exe'
    $roots = @()
    if ($env:VCToolsRedistDir) { $roots += $env:VCToolsRedistDir }
    if (Test-Path -LiteralPath $vswhere -PathType Leaf) {
        $installs = & $vswhere -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        foreach ($installation in $installs) {
            $redist = Join-Path $installation 'VC\Redist\MSVC'
            if (Test-Path -LiteralPath $redist) {
                $roots += Get-ChildItem -LiteralPath $redist -Directory |
                    Where-Object Name -Match '^\d+\.\d+\.\d+(\.\d+)?$' |
                    Sort-Object { [version]$_.Name } -Descending |
                    Select-Object -ExpandProperty FullName
            }
        }
    }
    foreach ($path in $roots) {
        $crt = Get-ChildItem -LiteralPath (Join-Path $path 'x64') -Directory -Filter 'Microsoft.VC*.CRT' -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'vcruntime140_1.dll') } |
            Select-Object -First 1
        if ($crt) { return $crt.FullName }
    }
    throw 'Missing x64 VC redistributable files. Install the Visual Studio Desktop C++ workload.'
}

$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$client = Join-Path $root 'clients\flutter'
$version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw 'Invalid VERSION.' }
$iscc = Find-InnoCompiler
$crt = Find-Redistributable
$python = (Get-Command python -CommandType Application | Select-Object -First 1).Source
$destination = Join-Path $root 'dist\flutter\windows'
$stem = "消息桥-$version-Windows-x64-Setup"
if ($env:MB_PREVIEW_ONLY -eq '1') { $stem += '-preview' }
$stage = Join-Path $root ('build\flutter\stage-' + [guid]::NewGuid().ToString('N'))
$app = Join-Path $stage 'app'
New-Item -ItemType Directory -Path $app -Force | Out-Null
try {
    $compiler = Join-Path $PSScriptRoot 'compile_app.py'
    & $python -I -B $compiler build windows
    if ($LASTEXITCODE -ne 0) { throw 'Flutter build failed.' }

    # Stage only application outputs. Do not include old engine directories,
    # provisioning files, symbols, development settings or build logs.
    $release = Join-Path $client 'build\windows\x64\runner\Release'
    foreach ($name in @(
        'message_bridge.exe', 'flutter_windows.dll', 'window_manager_plugin.dll',
        'screen_retriever_windows_plugin.dll', 'tray_manager_plugin.dll',
        'flutter_secure_storage_windows_plugin.dll', 'local_notifier_plugin.dll'
    )) {
        Copy-Item -LiteralPath (Join-Path $release $name) -Destination $app
    }
    $jni = Join-Path $release 'dartjni.dll'
    if (Test-Path -LiteralPath $jni) { Copy-Item -LiteralPath $jni -Destination $app }
    Copy-Item -LiteralPath (Join-Path $release 'data') -Destination $app -Recurse
    Get-ChildItem -LiteralPath $crt -File -Filter '*.dll' | Copy-Item -Destination $app
    foreach ($name in @('data\app.so', 'data\icudtl.dat', 'data\flutter_assets\assets\tray.ico',
                         'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
        if (-not (Test-Path -LiteralPath (Join-Path $app $name) -PathType Leaf)) {
            throw "Missing desktop runtime file $name"
        }
    }
    Push-Location -LiteralPath $root
    try {
        & $python 'scripts/flutter/package_engine.py' (Join-Path $app 'MessageBridge')
        if ($LASTEXITCODE -ne 0) { throw 'Engine packaging failed.' }
    } finally {
        Pop-Location
    }
    if (-not (Test-Path -LiteralPath (Join-Path $app 'MessageBridge\engine\bridge.exe') -PathType Leaf)) {
        throw 'Missing Windows engine.'
    }

    if (Test-Path -LiteralPath (Join-Path $app 'MessageBridge\Application.json')) {
        throw 'An external application configuration must not be bundled.'
    }
    & $python -I -B $compiler verify (Join-Path $app 'message_bridge.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Compiled application credential check failed.' }

    # Start the staged x64 app with no account/tray activity. Fails the
    # build on missing plugin DLLs, bad AOT assets, or incompatible workers.
    $probe = Start-Process -FilePath (Join-Path $app 'message_bridge.exe') -ArgumentList '--check-engine' -WorkingDirectory $app -PassThru
    try {
        if (-not $probe.WaitForExit(90000)) {
            $probe.Kill($true)
            throw 'Desktop engine self-test timed out.'
        }
        if ($probe.ExitCode -ne 0) { throw "Desktop self-test failed ($($probe.ExitCode))." }
    } finally {
        $probe.Dispose()
    }

    & $iscc '/Qp' "/DStageDir=$app" "/DProductVersion=$version" "/O$stage" "/F$stem" (Join-Path $PSScriptRoot 'setup.iss')
    if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed.' }
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    $output = Join-Path $destination "$stem.exe"
    Move-Item -LiteralPath (Join-Path $stage "$stem.exe") -Destination $output -Force
    Get-FileHash -Algorithm SHA256 -LiteralPath $output | Format-List
} finally {
    # This is a newly allocated directory, not a shared build cache.
    Remove-Item -LiteralPath $stage -Recurse -Force
}
