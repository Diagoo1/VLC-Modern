# LibVLC engine update (Win32). Takes the official VideoLAN package, keeps every file as published and adds only our
# VP8/VP9 plugin while VideoLAN ships an empty one. No compiler and no WSL. Never publishes.
#   .\tools\engine_update.ps1                        # newest 3.0.x: fetch, check, test, stage a candidate
#   .\tools\engine_update.ps1 -Version 3.0.25        # a given version
#   .\tools\engine_update.ps1 -Version 3.0.25 -Adopt # make it 'current' (previous -> 'rollback') and update every pin
# After -Adopt: test the program (docs/ai/LIBVLC_ENGINE_GATES.json), commit, tools\release.ps1, tools\publish-prep.ps1.
[CmdletBinding()]
param(
  [ValidatePattern('^3\.0\.\d+(\.\d+)?$')][string]$Version,
  [string]$Root = 'D:\VLCModern\Build',                   # working files: <Root>\libvlc-<Version>
  [string]$RuntimeStore = 'D:\VLCModern\Build\runtime',   # pinned runtimes (current/rollback)
  [string]$VpxPlugin,                                     # default: the pinned plugin inside the current runtime
  [switch]$Adopt
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'env.ps1')
$src = Split-Path $PSScriptRoot -Parent; $media = Join-Path $src 'tools\media'
function Step($m) { Write-Host "== $m" }
function Tool([string]$Name) { python -I (Join-Path $media $Name) @args; if ($LASTEXITCODE) { throw "$Name failed" } }

$pinFile = Join-Path $media 'libvlc-runtime.json'
$pin = Get-Content $pinFile -Raw | ConvertFrom-Json; $current = $pin.current
if (-not $Version) { $Version = Tool 'libvlc_fetch.py' latest }
Write-Host "current engine $($current.version), requested $Version"
$currentDir = Join-Path $RuntimeStore $(if ($current.dir) { $current.dir } else { "libvlc-$($current.version)-x86" })
if ($Version -eq $current.version) { Write-Host 'This version is already the current engine: nothing to do.'; return }

$work = Join-Path $Root "libvlc-$Version"; $cache = Join-Path $work 'cache'
$slot = "libvlc-$Version-x86"; $rt = Join-Path $RuntimeStore $slot; $done = Join-Path $RuntimeStore "$slot.json"

if (Test-Path $rt) {
  # A staged runtime is never overwritten: it must still be exactly what was tested.
  Tool 'runtime_tree.py' verify $rt $done staged | Out-Null
  Step "already staged and unchanged: $rt"
} else {
  Step 'fetch, verify, compare, bindings'
  & (Join-Path $media 'libvlc_update.ps1') -Version $Version -Work $work -OldVersion $current.version -Current $currentDir

  Step 'assemble'
  if (-not $VpxPlugin) { $VpxPlugin = Join-Path $currentDir 'plugins\codec\libvpx_plugin.dll' }
  $pkg = Join-Path $work 'package'
  Tool 'libvlc_assemble_candidate.py' (Join-Path $cache "vlc-$Version-win32.zip") $VpxPlugin $pkg $Version $currentDir

  Step 'VP8/VP9 encode and decode test'
  Tool 'libvlc_vpx_test.py' $pkg (Join-Path $work 'vpx-test')

  Step 'stage runtime'
  Tool 'libvlc_stage.py' $pkg $RuntimeStore $slot
}

if ($Adopt) {
  Step 'adopt'
  Tool 'libvlc_adopt.py' $src $RuntimeStore $slot
  Write-Host 'Adopted. Next: rebuild, test the program, commit, then tools\release.ps1 (previous engine: -Runtime rollback).'
} else { Write-Host "Candidate staged: $rt`nNext: .\tools\engine_update.ps1 -Version $Version -Adopt" }
