# One-command Win32 release: build -> integrity -> stage app + pinned LibVLC runtime -> manifest -> zip.
#   .\tools\release.ps1                      # current engine (tools/media/libvlc-runtime.json 'current')
#   .\tools\release.ps1 -Runtime rollback    # same app with the previous engine (rollback build)
# Status is FINAL only when the acceptance matrix has no open gate; otherwise CANDIDATE (never auto-approved).
# Engine update (new LibVLC): tools\engine_update.ps1 -Adopt, re-test docs/ai/LIBVLC_ENGINE_GATES.json, then run this script.
[CmdletBinding()]
param(
  [ValidateSet('current','rollback')][string]$Runtime = 'current',
  [string]$Out = 'D:\VLCModern\Build',
  [string]$RuntimeStore = 'D:\VLCModern\Build\runtime',
  [string]$Matrix = 'D:\VLCModern\QA_Reports\GATE_STATUS_CLASSIFIED_v2.csv',
  [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'env.ps1')
$src = Split-Path $PSScriptRoot -Parent
$pinFile = Join-Path $src 'tools\media\libvlc-runtime.json'
$tree = Join-Path $src 'tools\media\runtime_tree.py'
$pin = (Get-Content $pinFile -Raw | ConvertFrom-Json).$Runtime
$runtimeDir = Join-Path $RuntimeStore $(if ($pin.dir) { $pin.dir } else { 'libvlc-' + $pin.version + '-x86' })

# A newer engine is only mentioned: releases never change it, and work without a connection
try { $n = python -I (Join-Path $src 'tools\media\libvlc_fetch.py') newer $pin.version 2>$null; if ($n -and $Runtime -eq 'current') { Write-Host "NOTE: $n" } } catch {}

# 1 Build (release configuration only; QA_HOOK is never defined here)
if (-not $SkipBuild) { & (Join-Path $PSScriptRoot 'build.ps1') -Platform Win32; if (-not $?) { throw 'build failed' } }
$bin = Join-Path $src 'bin\Win32'; $exe = Join-Path $bin 'VLCModern.exe'
if (-not (Test-Path $exe)) { throw 'bin\Win32\VLCModern.exe missing' }

# 2 Integrity: PE i386 + Windows 6.1 (Win7 SP1) + no QA/test markers in the shipped EXE
$img = [IO.File]::ReadAllBytes($exe); $pe = [BitConverter]::ToInt32($img, 0x3C)
$machine = [BitConverter]::ToUInt16($img, $pe + 4); $osMajor = [BitConverter]::ToUInt16($img, $pe + 64); $osMinor = [BitConverter]::ToUInt16($img, $pe + 66)
if ($machine -ne 0x14C -or $osMajor -ne 6 -or $osMinor -ne 1) { throw "EXE is not i386 / OS 6.1 (machine 0x$('{0:X}' -f $machine), os $osMajor.$osMinor)" }
$ascii = [Text.Encoding]::ASCII.GetString($img); $wide = [Text.Encoding]::Unicode.GetString($img)
$markers = @('VLCQA_', 'QA_HOOK', 'ISO_KEYS', 'TQASeekBarCrack')
$found = @($markers | Where-Object { $ascii.Contains($_) -or $wide.Contains($_) })
if ($found) { throw "QA markers present in release EXE: $($found -join ', ')" }

# 3 Status from the acceptance matrix (FINAL only with zero open gates)
$rows = Import-Csv $Matrix -Encoding UTF8
$open = @($rows | Where-Object { $_.status -ne 'PASS' })
$status = if ($open.Count -eq 0) { 'FINAL' } else { 'CANDIDATE' }
$commit = (git -C $src rev-parse --short HEAD).Trim(); $dirty = [bool](git -C $src status --porcelain)
$name = "VLCModern-Win32-$commit-LibVLC$(if ($pin.build) { $pin.build } else { $pin.version })-$status" + $(if ($dirty) { '-dirty' } else { '' })
$engine = if ($pin.build) { $pin.build } else { $pin.version }
$stage = Join-Path $Out $name

# A stage folder someone has run the app from holds user data (library database, recovery,
# settings). Such a folder is never deleted: it is reported and left in place.
function Test-StageInUse([string]$Dir) {
  $man = Join-Path $Dir 'BUILD_MANIFEST.json'
  if (-not (Test-Path $man)) { return $true }
  $known = @{}; foreach ($e in (Get-Content $man -Raw | ConvertFrom-Json).files) { $known[$e.path.ToLowerInvariant()] = $true }
  $known['build_manifest.json'] = $true
  foreach ($x in Get-ChildItem $Dir -Recurse -File -Force) { if (-not $known.ContainsKey($x.FullName.Substring($Dir.Length + 1).Replace('\', '/').ToLowerInvariant())) { return $true } }
  return $false
}
# 4 Stage: app files (no recovery/state) + verified runtime + notices
if (Test-Path $stage) { if (Test-StageInUse $stage) { throw "$stage holds files that are not part of the package (app was run from it); move it aside first" }; Remove-Item -Recurse -Force $stage }
robocopy $bin $stage /E /XD recovery Cache /XF *.lock *.ini *.log /NFL /NDL /NJH /NJS | Out-Null
if ($LASTEXITCODE -ge 8) { throw 'robocopy failed' }
python -I $tree install $runtimeDir $pinFile $stage $Runtime; if ($LASTEXITCODE) { throw 'runtime install/verify failed' }
# The pinned plugins.dat predates the plugin files' timestamps, so LibVLC found every
# entry stale and loaded all plugins at each start. Regenerate it for the staged files
# (cache-gen must sit beside the staged libvlccore.dll; it is removed again).
$cacheGen = Join-Path $runtimeDir 'vlc-cache-gen.exe'
if (-not (Test-Path $cacheGen)) { throw "vlc-cache-gen.exe not found: $cacheGen" }
# ZIP stores times in 2-second steps: give every plugin an even-second time first, or
# an extracted portable copy sees odd-second plugins as modified (stale cache again).
foreach ($p in Get-ChildItem (Join-Path $stage 'plugins') -Recurse -File -Filter *.dll) {
  $t = $p.LastWriteTime; $p.LastWriteTime = $t.Date.AddSeconds([math]::Floor($t.TimeOfDay.TotalSeconds / 2) * 2) }
$stagedGen = Join-Path $stage 'vlc-cache-gen.exe'; Copy-Item $cacheGen $stagedGen -Force
try { & $stagedGen (Join-Path $stage 'plugins'); if ($LASTEXITCODE) { throw 'vlc-cache-gen failed' } } finally { Remove-Item $stagedGen -Force }
New-Item -ItemType Directory -Force (Join-Path $stage 'licenses') | Out-Null
Copy-Item (Join-Path $src 'LICENSE') (Join-Path $stage 'licenses\VLCModern-GPL-3.0.txt') -Force
Copy-Item (Join-Path $src 'COPYRIGHT.md') (Join-Path $stage 'licenses\VLCModern-COPYRIGHT.txt') -Force
Copy-Item (Join-Path $src 'res\fonts\SidraPro-OFL.txt') (Join-Path $stage 'licenses\SidraPro-OFL.txt') -Force
foreach ($name in 'LUCIDE_LICENSE', 'FLUENT_ICONS_LICENSE', 'MATERIAL_SYMBOLS_LICENSE', 'PHOSPHOR_LICENSE', 'MINGCUTE_LICENSE') {
  Copy-Item (Join-Path $src "third_party\$name.txt") (Join-Path $stage "licenses\$name.txt") -Force
}
Copy-Item (Join-Path $src 'THIRD_PARTY_NOTICES.md') (Join-Path $stage 'licenses\THIRD_PARTY_NOTICES.md') -Force
foreach ($n in 'LibVLC-COPYING.txt', 'RUNTIME_PROVENANCE.json') { $p = Join-Path $runtimeDir $n; if (Test-Path $p) { Copy-Item $p (Join-Path $stage "licenses\$n") -Force } }
@"
LibVLC $engine runtime shipped with VLC Modern.
Source: $($pin.source)
Unmodified files: $(if ($pin.source_code) { $pin.source_code } else { "https://download.videolan.org/pub/videolan/vlc/$($pin.version)/vlc-$($pin.version).tar.xz" })
Files built by VLC Modern: $(if ($pin.modified) { $pin.modified -join ', ' } else { 'none' }) (LGPL-2.1-or-later).
Their source, patches and build recipe: VLC Modern source tree tools/media/libvlc-patches and tools/media/libvlc-build.
"@ | Set-Content (Join-Path $stage 'licenses\LIBVLC-SOURCE.txt') -Encoding UTF8

# 5 Manifest + zip
$files = Get-ChildItem $stage -Recurse -File | ForEach-Object { [ordered]@{ path = $_.FullName.Substring($stage.Length + 1).Replace('\', '/'); bytes = $_.Length; sha256 = (Get-FileHash $_.FullName).Hash } }
[ordered]@{ name = $name; status = $status; open_gates = $open.Count; open_gate_ids = @($open | ForEach-Object id); commit = $commit; dirty = $dirty
  built_utc = (Get-Date).ToUniversalTime().ToString('s') + 'Z'; exe = [ordered]@{ machine = 'i386'; os_version = '6.1'; sha256 = (Get-FileHash $exe).Hash }
  runtime = $pin; files = $files } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $stage 'BUILD_MANIFEST.json') -Encoding UTF8
$zip = "$stage.zip"; if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
$zipHash = (Get-FileHash $zip).Hash; "$zipHash  $(Split-Path $zip -Leaf)" | Set-Content "$zip.sha256" -Encoding ASCII
# Keep only this build of the same runtime slot (no accumulation)
Get-ChildItem $Out -Filter "VLCModern-Win32-*-LibVLC$engine-*" | Where-Object { $_.FullName -notlike "$stage*" } | ForEach-Object {
  if ($_.PSIsContainer -and (Test-StageInUse $_.FullName)) { Write-Warning "kept $($_.Name): it holds user data (app was run from it)" } else { Remove-Item $_.FullName -Recurse -Force } }
[ordered]@{ status = $status; open_gates = $open.Count; stage = $stage; zip = $zip; zip_sha256 = $zipHash; files = $files.Count } | ConvertTo-Json
