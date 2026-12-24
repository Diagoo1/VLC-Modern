# LibVLC engine update (Win32) for the three lines VideoLAN publishes. Uses the official package as it is and adds only our
# VP8/VP9 plugin when theirs is empty. No compiler and no WSL. Never publishes.
#   .\tools\engine_update.ps1                        # where the three lines stand and whether the program fits each (seconds)
#   .\tools\engine_update.ps1 -Line release          # newest published 3.0.x: download, check, test, stage a candidate
#   .\tools\engine_update.ps1 -Line next             # the coming 3.0.x (nightly), to test early
#   .\tools\engine_update.ps1 -Line v4               # LibVLC 4: the same, plus the list of what must be ported
#   ... -Adopt                                       # make it 'current' (previous -> 'rollback') and update every pin
# -Version 3.0.23 takes one published version. A nightly can be adopted for testing; publish-prep.ps1 refuses to release it.
# After -Adopt: test the program (docs/ai/LIBVLC_ENGINE_GATES.json), commit, tools\release.ps1, tools\publish-prep.ps1.
[CmdletBinding()]
param(
  [ValidateSet('release', 'next', 'v4')][string]$Line,
  [ValidatePattern('^[34]\.\d+\.\d+(\.\d+)?$')][string]$Version,
  [string]$Root = 'D:\VLCModern\Build',                   # working files: <Root>\libvlc-<build>
  [string]$RuntimeStore = 'D:\VLCModern\Build\runtime',   # pinned runtimes (current/rollback)
  [string]$VpxPlugin,                                     # default: the pinned plugin inside the current runtime
  [switch]$Adopt
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'env.ps1')
$src = Split-Path $PSScriptRoot -Parent; $media = Join-Path $src 'tools\media'; $headers = Join-Path $Root 'libvlc-headers'
function Step($m) { Write-Host "== $m" }
function Tool([string]$Name, [int[]]$Accept = 0) { python -I (Join-Path $media $Name) @args; if ($LASTEXITCODE -notin $Accept) { throw "$Name failed" } }

$pin = Get-Content (Join-Path $media 'libvlc-runtime.json') -Raw | ConvertFrom-Json; $current = $pin.current
$currentBuild = if ($current.build) { $current.build } else { $current.version }
$currentDir = Join-Path $RuntimeStore $(if ($current.dir) { $current.dir } else { "libvlc-$($current.version)-x86" })
Write-Host "current engine: LibVLC $currentBuild"

if (-not $Line -and -not $Version) {
  $rows = foreach ($l in 'release', 'next', 'v4') {
    $p = Tool 'libvlc_fetch.py' 0 find $l | ConvertFrom-Json
    $r = Tool 'libvlc_report.py' (0, 3) $src $p.ref $headers --brief | ConvertFrom-Json
    [pscustomobject]@{ Line = $l; Build = $p.build; Kind = $(if ($p.preview) { "nightly $($p.date)" } else { 'published' })
      Program = $(if ($r.fits) { 'fits' } else { "porting needed: $($r.issues) points, $($r.not_in_guide + $r.guide_out_of_date) without a current guide" })
      Next = $(if ($p.build -eq $currentBuild) { 'in use' } elseif (-not $r.fits) { "report: -Line $l" } elseif ($p.preview) { "test early: -Line $l" } else { "update: -Line $l" }) }
  }
  $rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
  return
}

$want = if ($Version) { $Version } else { $Line }
$found = Tool 'libvlc_fetch.py' 0 find $want | ConvertFrom-Json; $build = $found.build
Write-Host "requested: LibVLC $build$(if ($found.preview) { " (nightly $($found.date))" })"
if ($build -eq $currentBuild) { Write-Host 'This is already the current engine: nothing to do.'; return }

$work = Join-Path $Root "libvlc-$build"
$slot = "libvlc-$build-x86"; $rt = Join-Path $RuntimeStore $slot; $done = Join-Path $RuntimeStore "$slot.json"

if (Test-Path $rt) {
  # A staged runtime is never overwritten: it must still be exactly what was tested.
  Tool 'runtime_tree.py' 0 verify $rt $done staged | Out-Null
  Step "already staged and unchanged: $rt"
} else {
  if ($Adopt) {   # known in seconds, before the download
    $r = Tool 'libvlc_report.py' (0, 3) $src $found.ref $headers --brief | ConvertFrom-Json
    if (-not $r.fits) { throw "not adopted: the program must be ported to LibVLC $build first ($($r.issues) points). Run the same command without -Adopt for the report" }
  }
  Step 'download and verify'
  $info = Join-Path $work 'package.json'; $pkg = Join-Path $work 'package'
  $got = Tool 'libvlc_fetch.py' 0 get $want (Join-Path $work 'cache'); $file = $got | ConvertFrom-Json
  # The nightly folder moves on every day: go on with exactly what was downloaded.
  if ($file.build -ne $build) { throw "VideoLAN published $($file.build) meanwhile: run again" }
  [IO.File]::WriteAllText($info, $got)

  Step 'assemble'
  if (-not $VpxPlugin) { $VpxPlugin = Join-Path $currentDir 'plugins\codec\libvpx_plugin.dll' }
  Tool 'libvlc_assemble_candidate.py' 0 $info $VpxPlugin $pkg $currentDir

  Step 'VP8/VP9 encode and decode test'
  Tool 'libvlc_vpx_test.py' 0 $pkg (Join-Path $work 'vpx-test')

  Step 'does the program fit it'
  $report = Join-Path $work 'report.txt'
  Tool 'libvlc_report.py' (0, 3) $src $found.ref $headers --package $pkg --current $currentDir --json (Join-Path $work 'report.json') --port (Join-Path $work 'port') | Tee-Object -FilePath $report
  $fits = $LASTEXITCODE -eq 0
  Step 'what is new in it, and what the program can do with it'
  Tool 'libvlc_whatsnew.py' 0 $src $found.ref $headers $current.version $pkg $currentDir (Join-Path $work 'new.md')
  Write-Host "Details: $(Join-Path $work 'new.md')"
  if (-not $fits) {
    Write-Host "Engine $build works by itself, but the program must be ported first. Nothing was staged or changed.`nReport: $report`nPort: $(Join-Path $work 'port\port.md') (every point with its places in the code) and port.inc (Delphi declarations)"
    if ($Adopt) { throw 'not adopted: the program does not fit this engine yet' }
    $global:LASTEXITCODE = 0; return
  }

  Step 'does it play as the current engine does'
  Tool 'libvlc_play_test.py' (0, 3) $pkg $currentDir (Join-Path $work 'play-test')
  if ($LASTEXITCODE -eq 3) { throw "engine $build plays worse than the current one (LOST lines above): nothing was staged or changed" }

  Step 'stage runtime'
  Tool 'libvlc_stage.py' 0 $pkg $RuntimeStore $slot
}

if ($Adopt) {
  Step 'adopt'
  Tool 'libvlc_adopt.py' 0 $src $RuntimeStore $slot
  if ($found.preview) { Write-Warning 'This engine is a nightly: for testing only, publish-prep.ps1 will not make a release from it.' }
  Write-Host 'Adopted. Next: rebuild, test the program, commit, then tools\release.ps1 (previous engine: -Runtime rollback).'
} else { Write-Host "Candidate staged: $rt`nNext: the same command with -Adopt" }
