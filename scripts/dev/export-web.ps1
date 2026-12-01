param([ValidateSet('preview','main','modelscope_ai')][string]$Variant='preview',[switch]$Baseline,[switch]$WithMusic,[switch]$FixtureMusic,[ValidatePattern('^[a-z0-9-]*$')][string]$Attempt='',[ValidateSet('github','modelscope')][string]$Deployment='')
$ErrorActionPreference='Stop'
$repo=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$arguments=@((Join-Path $repo 'tools/web_build.py'),'--variant',$Variant)
if ($Deployment) { $arguments+=@('--deployment',$Deployment.ToLowerInvariant()) }
if ($Baseline) { $arguments+='--baseline' }
if ($WithMusic) { $arguments+='--with-music' }
if ($FixtureMusic) { $arguments+='--fixture-music' }
if ($Attempt) { $arguments+=@('--attempt',$Attempt) }
Push-Location $repo
try { & python @arguments; if ($LASTEXITCODE -ne 0) { throw 'Web build failed; see isolated build logs.' } }
finally { Pop-Location }
