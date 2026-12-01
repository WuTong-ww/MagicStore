[CmdletBinding()]
param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$lock = (Get-Content (Join-Path $root 'scripts/dev/toolchain.json') -Raw | ConvertFrom-Json).web_size_template
$engineRoot = Join-Path $root '.tools/websize/engine'
$godotSource = Join-Path $engineRoot 'godot'
$emsdkRoot = Join-Path $engineRoot 'emsdk'
$venv = Join-Path $engineRoot 'scons-venv'
$template = Join-Path $root '.tools/templates/web_size_release.zip'
$profilePath = Join-Path $root $lock.build_profile.path
$profileText = (Get-Content -LiteralPath $profilePath -Raw -Encoding UTF8).Replace("`r`n", "`n")
$profileBytes = [Text.Encoding]::UTF8.GetBytes($profileText)
$profileHasher = [System.Security.Cryptography.SHA256]::Create()
try {
    $profileDigest = $profileHasher.ComputeHash($profileBytes)
    $profileHash = ([BitConverter]::ToString($profileDigest)).Replace('-', '').ToLowerInvariant()
} finally {
    $profileHasher.Dispose()
}
if ($profileHash -ne $lock.build_profile.sha256) {
    throw 'The Web build profile does not match its lock.'
}

function Invoke-Native([string]$Command, [string[]]$Arguments) {
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command failed with exit code $LASTEXITCODE"
    }
}

function Get-LockedSource([string]$Url, [string]$Tag, [string]$Commit, [string]$Directory) {
    if (-not (Test-Path -LiteralPath $Directory)) {
        Invoke-Native git @('clone', '--depth', '1', '--branch', $Tag, $Url, $Directory)
    }
    $actual = Invoke-Native git @('-C', $Directory, 'rev-parse', 'HEAD')
    if ($actual -ne $Commit) {
        throw "Source at $Directory has commit $actual, expected $Commit"
    }
}

if (-not $VerifyOnly) {
    New-Item -ItemType Directory -Path $engineRoot -Force | Out-Null
    Get-LockedSource 'https://github.com/godotengine/godot.git' $lock.godot_tag $lock.godot_commit $godotSource
    Get-LockedSource 'https://github.com/emscripten-core/emsdk.git' $lock.emscripten_version $lock.emsdk_commit $emsdkRoot

    $emsdk = Join-Path $emsdkRoot 'emsdk.ps1'
    Invoke-Native $emsdk @('install', $lock.emscripten_version)
    Invoke-Native $emsdk @('activate', $lock.emscripten_version)
    & (Join-Path $emsdkRoot 'emsdk_env.ps1')
    if (Test-Path Env:EM_CACHE) {
        Remove-Item Env:EM_CACHE
    }
    $emcc = Invoke-Native emcc @('--version')
    if (($emcc | Select-Object -First 1) -notmatch [regex]::Escape($lock.emscripten_version)) {
        throw "Emscripten is not at version $($lock.emscripten_version)"
    }

    if (-not (Test-Path -LiteralPath $venv)) {
        Invoke-Native python @('-m', 'venv', $venv)
    }
    $python = Join-Path $venv 'Scripts/python.exe'
    Invoke-Native $python @('-m', 'pip', 'install', "scons==$($lock.scons_version)")
    Push-Location -LiteralPath $godotSource
    try {
        $sconsArguments = @('-m', 'SCons') + $lock.arguments + @("build_profile=$profilePath")
        Invoke-Native $python $sconsArguments
    } finally {
        Pop-Location
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $template) -Force | Out-Null
    $built = Join-Path $godotSource 'bin/godot.web.template_release.wasm32.nothreads.zip'
    Invoke-Native $python @((Join-Path $root 'tools/web_engine_template.py'), $built, $template)
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zipHash = (Get-FileHash -LiteralPath $template -Algorithm SHA256).Hash.ToLowerInvariant()
$archive = [System.IO.Compression.ZipFile]::OpenRead($template)
try {
    $wasm = $archive.GetEntry('godot.wasm')
    if ($null -eq $wasm) {
        throw 'godot.wasm is missing from the Web template.'
    }
    $stream = $wasm.Open()
    try {
        $hash = [System.Security.Cryptography.SHA256]::Create()
        try {
            $wasmHash = ([BitConverter]::ToString($hash.ComputeHash($stream))).Replace('-', '').ToLowerInvariant()
        } finally {
            $hash.Dispose()
        }
    } finally {
        $stream.Dispose()
    }
} finally {
    $archive.Dispose()
}

$matchesLock = $zipHash -eq $lock.zip_sha256 -and $wasmHash -eq $lock.wasm_sha256
Write-Output "ZIP SHA-256 $zipHash"
Write-Output "WASM SHA-256 $wasmHash"
Write-Output "Matches lock $matchesLock"
if ($env:GITHUB_OUTPUT) {
    "matches_lock=$($matchesLock.ToString().ToLowerInvariant())" >> $env:GITHUB_OUTPUT
}
if ($VerifyOnly -and -not $matchesLock) {
    throw 'Local Web template does not match the lock.'
}
