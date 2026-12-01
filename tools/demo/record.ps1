param([switch]$Probe)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$godot = Join-Path $repo '.tools/godot/Godot_v4.6.3-stable_win64_console.exe'
$demo = Join-Path $repo '.tools/demo'
$id = [Guid]::NewGuid().ToString('N')
$rawRoot = Join-Path $demo 'raw'
$raw = Join-Path $rawRoot $id
$stage = Join-Path $demo "stage/$id"
$userDir = Join-Path $demo "user/$id"
$config = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'plan.json') -Raw -Encoding UTF8 | ConvertFrom-Json

if (!(Test-Path -LiteralPath $godot) -or !(Test-Path -LiteralPath (Join-Path $repo '.godot/imported'))) {
    throw 'Prepare the repository Godot 4.6.3 executable and import cache first.'
}
if (Get-Process -Name '*godot*' -ErrorAction SilentlyContinue) {
    throw 'A Godot instance is already running. Retry when it has closed.'
}
New-Item -ItemType Directory -Force -Path $raw, $stage, $userDir | Out-Null
# Stage the Movie Maker profile, which Godot reads before loading the scene.
# The tracked project and export settings retain their production dimensions.
$settings = [IO.File]::ReadAllText((Join-Path $repo 'project.godot'))
foreach ($axis in @('width','height')) {
    foreach ($key in @("viewport_$axis","window_$($axis)_override")) {
        $pattern = "(?m)^window/size/$($key)\.movie=\d+\r?$"
        if ($settings -notmatch $pattern) { throw "Movie profile does not have $key." }
        $settings = $settings -replace $pattern, "window/size/$key.movie=$($config.$axis)"
    }
}
$settings += [Environment]::NewLine + "[editor]" + [Environment]::NewLine + "movie_writer/mjpeg_quality=1.0" + [Environment]::NewLine
[IO.File]::WriteAllText((Join-Path $stage 'project.godot'),$settings,[Text.UTF8Encoding]::new($false))
foreach ($item in @('assets','data','scripts','scenes','tools','tests','themes','shaders','.godot')) {
    New-Item -ItemType Junction -Path (Join-Path $stage $item) -Target (Join-Path $repo $item) | Out-Null
}
$stem = if ($Probe) { 'probe' } else { 'main' }
$movie = (Join-Path $raw "$stem.avi").Replace('\','/')
$markers = (Join-Path $stage "$stem-shots.json").Replace('\','/')
$log = Join-Path $rawRoot "$stem.log"
$oldAppData = $env:APPDATA
$oldDemoData = $env:MAGICSTORE_DEMO_APPDATA
$env:APPDATA = $userDir
$env:MAGICSTORE_DEMO_APPDATA = $userDir
try {
    $argsForGodot = @('--path',$stage,'--fixed-fps',[string]$config.fps,'--disable-vsync')
    if ($Probe) {
        $argsForGodot += @('--resolution',"$($config.width)x$($config.height)",'--quit-after','2400')
    } else {
        $argsForGodot += @('--write-movie',$movie,'--quit-after','7200')
    }
    $argsForGodot += @('res://scenes/dev/demo_director.tscn','--',"--markers=$markers")
    if ($Probe) { $argsForGodot += '--probe' }
    if (Get-Process -Name '*godot*' -ErrorAction SilentlyContinue) {
        throw 'Another Godot instance started during preparation.'
    }
    $ErrorActionPreference = 'Continue'
    & $godot @argsForGodot 2>&1 | ForEach-Object { "$_" } | Tee-Object -FilePath $log
    $ret = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($ret -ne 0 -or (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR:|^ERROR:' -Quiet)) {
        throw "Demo run failed (exit $ret). See $log"
    }
    $receipt = Get-Content -LiteralPath $markers -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($receipt.failures.Count -or $receipt.shots.Count -ne $config.shots.Count -or
        $receipt.fps -ne $config.fps -or $receipt.width -ne $config.width -or
        $receipt.height -ne $config.height -or [bool]$receipt.probe -ne [bool]$Probe) {
        throw 'Incomplete or mismatched render markers.'
    }
    if (!$Probe) {
        $receipt | Add-Member -NotePropertyName 'movie' -NotePropertyValue "raw/$id/main.avi"
        $receipt | Add-Member -NotePropertyName 'movie_sha256' -NotePropertyValue (Get-FileHash -LiteralPath $movie).Hash.ToLowerInvariant()
        $receiptPath = Join-Path $raw 'shots.json'
        $receiptText = ConvertTo-Json -InputObject $receipt -Depth 10
        [IO.File]::WriteAllText($receiptPath,$receiptText,[Text.UTF8Encoding]::new($false))
        Copy-Item -LiteralPath $receiptPath -Destination (Join-Path $demo 'shots.json') -Force
    }
} finally {
    $env:APPDATA = $oldAppData
    $env:MAGICSTORE_DEMO_APPDATA = $oldDemoData
}
