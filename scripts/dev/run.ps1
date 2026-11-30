param([switch]$Editor, [switch]$Test, [switch]$Export, [switch]$WithMusic, [string[]]$GameArgs = @())
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$exportStageBase = [IO.Path]::GetTempPath()
if ($WithMusic -and !$Export) { throw '-WithMusic requires -Export.' }
$lock = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'toolchain.json') -Raw | ConvertFrom-Json
$engine = Join-Path $repo ".tools/godot/Godot_v$($lock.version)-stable_win64_console.exe"
if (!(Test-Path -LiteralPath $engine)) { throw 'Run scripts/dev/bootstrap.ps1 first.' }
function Invoke-Godot([string[]]$GodotArgs) {
    # Windows PowerShell wraps native stderr in ErrorRecord, including plain warnings.
    $ErrorActionPreference = 'Continue'
    $output = & $engine @GodotArgs 2>&1
    $code = $LASTEXITCODE
    $output | ForEach-Object { Write-Host $_ }
    if ($code -ne 0 -or ($output -match 'SCRIPT ERROR:|ERROR:').Count -gt 0) { throw "Godot validation failed (exit $code)." }
}
function Test-OptionalLocalArt([string]$RelativeConfig) {
    $metadata = Get-Content -LiteralPath (Join-Path $repo $RelativeConfig) -Raw -Encoding UTF8 | ConvertFrom-Json
    if (!($metadata.PSObject.Properties.Name -contains 'local_audit_descriptor')) { return $true }
    if (!($metadata.local_audit_descriptor -is [string])) { throw 'Local art audit descriptor must be a relative path.' }
    $auditOutput = & python -B (Join-Path $repo 'tools/art/local_audit.py') --workspace $repo --descriptor $metadata.local_audit_descriptor
    if ($LASTEXITCODE -ne 0) { throw 'Optional art audit metadata is corrupt; it cannot be treated as a skip.' }
    $audit = ($auditOutput -join "`n") | ConvertFrom-Json
    if ($audit.status -in @('retired', 'skipped')) {
        Write-Host "SKIP LOCAL ART: $RelativeConfig / $($audit.code); no archived image acceptance claimed."
        return $false
    }
    return $true
}
# Redirect only this process and its children; never change machine/user settings.
# Godot still uses user://. Its Windows APPDATA parent is now on the project drive.
$savedEnvironment = @{}
$savedCondaDllSearch = [Environment]::GetEnvironmentVariable('CONDA_DLL_SEARCH_MODIFICATION_ENABLE', 'Process')
$runtimePaths = @{
    APPDATA = Join-Path $repo '.runtime/appdata'
    LOCALAPPDATA = Join-Path $repo '.runtime/localappdata'
    TEMP = Join-Path $repo '.runtime/temp'
    TMP = Join-Path $repo '.runtime/temp'
}
if ($Test) {
    $runtimePaths.APPDATA = Join-Path $repo '.tools/test-appdata'
    $runtimePaths.LOCALAPPDATA = Join-Path $repo '.tools/test-localappdata'
    $runtimePaths.TEMP = Join-Path $repo '.tools/test-temp'
    $runtimePaths.TMP = $runtimePaths.TEMP
}
foreach ($name in $runtimePaths.Keys) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
try {
    if ($Test) {
        # Conda Python on Windows needs its bundled OpenSSL DLL search enabled.
        # This affects this test process and its children only.
        [Environment]::SetEnvironmentVariable('CONDA_DLL_SEARCH_MODIFICATION_ENABLE', '1', 'Process')
    }
    foreach ($name in $runtimePaths.Keys) {
        New-Item -ItemType Directory -Force -Path $runtimePaths[$name] | Out-Null
        [Environment]::SetEnvironmentVariable($name, $runtimePaths[$name], 'Process')
    }
    if ((& $engine --version) -ne $lock.version_output) { throw 'Engine version differs from toolchain.json.' }
    # Fresh source ZIPs do not include Godot's generated .godot/imported cache.
    # Import once before launching the runtime/editor so FontFile and PNG resources exist.
    $fontImportDir = Join-Path $repo '.godot/imported'
    $fontImportExists = $false
    if (Test-Path -LiteralPath $fontImportDir) {
        $fontImportExists = [bool](Get-ChildItem -LiteralPath $fontImportDir -Filter 'NotoSansSC*.fontdata' -ErrorAction SilentlyContinue | Select-Object -First 1)
    }
    if (!$fontImportExists -and !$Test) {
        Invoke-Godot @('--headless', '--path', $repo, '--import')
    }
    if ($Test) {
        Invoke-Godot @('--headless', '--path', $repo, '--import')
        $titleRunId = 'title_full_' + [Guid]::NewGuid().ToString('N')
        $titleLogDir = Join-Path $repo (".tools/r3-title/full-runs/" + $titleRunId)
        $titleSaveRoot = "res://.tools/r3-title/full-saves/" + $titleRunId
        New-Item -ItemType Directory -Path $titleLogDir | Out-Null
        $seen = @{}
        $targetCount = 0
        $failedTargets = [Collections.Generic.List[string]]::new()
        $suites = @(Get-ChildItem -LiteralPath (Join-Path $repo 'tests/suites') -Filter '*.txt' -File | Sort-Object Name)
        if (!$suites.Count) { throw 'No test suite manifests found.' }
        Write-Host "TITLE_FULL_RUN_ID $titleRunId"
        $previousPythonPath = $env:PYTHONPATH
        $previousPath = $env:Path
        Push-Location -LiteralPath $repo
        try {
            $testVenv = Join-Path $repo '.tools/r4-b/venv/Scripts'
            if (Test-Path -LiteralPath (Join-Path $testVenv 'python.exe')) { $env:Path = "$testVenv;$previousPath" }
            $pythonRoots = @($repo)
            $artPython = Join-Path $repo '.tools/r4-b/python'
            if (Test-Path -LiteralPath $artPython) { $pythonRoots += $artPython }
            if ($env:PYTHONPATH) { $pythonRoots += $env:PYTHONPATH }
            $env:PYTHONPATH = $pythonRoots -join [IO.Path]::PathSeparator
            foreach ($suite in $suites) {
                foreach ($entry in (Get-Content -Encoding UTF8 -LiteralPath $suite.FullName)) {
                    $line = $entry.Trim()
                    if (!$line -or $line.StartsWith('#')) { continue }
                    $fields = @($line.Split('|') | ForEach-Object { $_.Trim() })
                    $group = ''
                    $relative = $fields[0]
                    if ($fields.Count -gt 1) { $group = $fields[0]; $relative = $fields[1] }
                    $relative = $relative -creplace '^res://',''
                    if ($relative -notmatch '^(tests|scripts/dev|tools)/' -or $relative -match '\.\.|[:\\]' -or !(Test-Path -LiteralPath $relative)) {
                        throw "Invalid test target in $($suite.Name): $line"
                    }
                    $arguments = @($fields | Select-Object -Skip 2 | ForEach-Object {
                        $_.Replace('{run}', $titleRunId).Replace('{saves}', $titleSaveRoot)
                    })
                    $key = (@($relative) + $arguments) -join '|'
                    if ($seen.ContainsKey($key)) { continue }
                    if ($group.StartsWith('local:') -and !(Test-OptionalLocalArt $group.Substring(6))) { continue }
                    $targetCount++
                    Write-Host "TEST $key"
                    try {
                        if ($group -eq 'unittest') {
                            & python -B -m unittest discover -s $relative -p 'test_*.py' -v
                            if ($LASTEXITCODE -ne 0) { throw "Python discovery failed: $relative" }
                            foreach ($file in (Get-ChildItem -File -LiteralPath $relative -Filter 'test_*.py')) {
                                $seen["$relative/$($file.Name)"] = $true
                            }
                        } else {
                            switch ([IO.Path]::GetExtension($relative)) {
                                '.gd' {
                                    $options = @('--headless', '--path', $repo)
                                    if ($group.StartsWith('title:')) {
                                        $options += @('--log-file', (Join-Path $titleLogDir ($group.Substring(6) + '.native.log')))
                                    }
                                    $options += @('--script', "res://$relative")
                                    if ($arguments.Count) { $options += @('--') + $arguments }
                                    Invoke-Godot $options
                                }
                                '.py'  { & python -B $relative @arguments }
                                '.cjs' { & node $relative @arguments }
                                '.ps1' { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $relative @arguments }
                                default { throw "Unsupported test target: $relative" }
                            }
                            if ($LASTEXITCODE -ne 0) { throw "Test failed: $key (exit $LASTEXITCODE)" }
                        }
                    } catch {
                        $failedTargets.Add($key)
                        Write-Host "FAIL $key / $_"
                    }
                    $seen[$key] = $true
                }
            }
            Write-Host "Suite targets: $targetCount executed, $($failedTargets.Count) failed."
            if ($failedTargets.Count) { throw ("Failed test targets: " + ($failedTargets -join ', ')) }
        } finally {
            [Environment]::SetEnvironmentVariable('PYTHONPATH', $previousPythonPath, 'Process')
            $env:Path = $previousPath
            Pop-Location
        }
    } elseif ($Export) {
        # Build from a fresh input tree. Default packages never contain local music.
        $stageDir = Join-Path $exportStageBase ('MagicStore-export-' + [Guid]::NewGuid().ToString('N'))
        $stageArgs = @('-B', (Join-Path $repo 'tools/music_build.py'), '--stage-from', $repo, '--stage-to', $stageDir)
        if ($WithMusic) { $stageArgs += '--with-music' }
        $stageJson = & python @stageArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Host ($stageJson -join "`n")
            throw 'Isolated export staging failed.'
        }
        $stageReport = ($stageJson -join "`n") | ConvertFrom-Json
        if ($stageReport.status -ne 'complete') { throw 'Isolated export staging did not complete.' }
        $stagePreset = Join-Path $stageDir 'export_presets.cfg'
        $presetText = [IO.File]::ReadAllText($stagePreset)
        foreach ($template in @('windows_debug_x86_64.exe', 'windows_release_x86_64.exe')) {
            $templatePath = Join-Path $repo ('.tools/templates/' + $template)
            if (!(Test-Path -LiteralPath $templatePath)) { throw 'Run scripts/dev/bootstrap.ps1 -WithExportTemplates first.' }
            $presetText = $presetText.Replace('res://.tools/templates/' + $template, $templatePath.Replace('\', '/'))
        }
        [IO.File]::WriteAllText($stagePreset, $presetText, (New-Object Text.UTF8Encoding($false)))
        Invoke-Godot @('--headless', '--path', $stageDir, '--import')
        $outDir = Join-Path $repo 'build/windows'
        New-Item -ItemType Directory -Force -Path $outDir | Out-Null
        Invoke-Godot @('--headless', '--path', $stageDir, '--export-release', 'Windows Desktop', (Join-Path $outDir 'ZeroHourStore.exe'))
        [IO.File]::WriteAllText((Join-Path $outDir 'music-stage-receipt.json'), ($stageJson -join "`n"), (New-Object Text.UTF8Encoding($false)))
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'play-export.ps1') -Destination (Join-Path $outDir 'play-export.ps1') -Force
        $licenseDir = Join-Path $outDir 'licenses'
        New-Item -ItemType Directory -Force -Path $licenseDir | Out-Null
        foreach ($licenseFile in @('docs/GODOT-LICENSE.txt', 'docs/GODOT-COPYRIGHT.txt', 'docs/third-party.md', 'assets/fonts/OFL.txt', 'assets/fonts/ZhiMangXing-OFL.md', 'assets/fonts/LongCang-OFL.md')) {
            Copy-Item -LiteralPath (Join-Path $repo $licenseFile) -Destination $licenseDir -Force
        }
        @'
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0play-export.ps1"
if errorlevel 1 pause
'@ | Set-Content -LiteralPath (Join-Path $outDir 'StartGame.cmd') -Encoding ASCII
        Write-Host "Portable game entry: $(Join-Path $outDir 'StartGame.cmd')"
    } elseif ($Editor) {
        & $engine --path $repo --editor @GameArgs
        if ($LASTEXITCODE -ne 0) { throw "Godot editor failed (exit $LASTEXITCODE)." }
    } else {
        & $engine --path $repo @GameArgs
        if ($LASTEXITCODE -ne 0) { throw "Godot game failed (exit $LASTEXITCODE)." }
    }
} finally {
    [Environment]::SetEnvironmentVariable('CONDA_DLL_SEARCH_MODIFICATION_ENABLE', $savedCondaDllSearch, 'Process')
    foreach ($name in $savedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
}
