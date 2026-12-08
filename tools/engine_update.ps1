# One-command LibVLC engine update (Win32): fetch+verify -> compare -> patch check -> isolated WSL build -> verify
# -> package -> stage runtime -> (optional) adopt pins. Never publishes, never touches the default WSL distro.
#   .\tools\engine_update.ps1 -Version 3.0.25                       # build + stage candidate only
#   .\tools\engine_update.ps1 -Version 3.0.25 -Adopt                # also make it 'current' (previous -> 'rollback')
#   .\tools\engine_update.ps1 -Version 3.0.25 -Rootfs <ubuntu-noble-wsl-amd64-wsl.rootfs.tar.gz>  # if the distro is gone
# After -Adopt: rebuild + re-test only docs/ai/LIBVLC_ENGINE_GATES.json, then .\tools\release.ps1.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidatePattern('^3\.0\.\d+$')][string]$Version,
  [string]$Root = 'D:\VLCModern\Build',
  [string]$RuntimeStore = 'D:\VLCModern\Build\runtime',   # pinned runtimes (current/rollback), read for comparison
  [string]$StageDir,                                      # default <RuntimeStore>\libvlc-<Version>-x86 (never overwritten)
  [string]$Distro = 'VLCModernBuild',
  [string]$Rootfs,
  [string]$RootfsSha256 = '8251e27f',   # prefix recorded in tools/media/libvlc-build/README.md; full value from cloud-images.ubuntu.com SHA256SUMS
  [switch]$Adopt,
  [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$src = Split-Path $PSScriptRoot -Parent; $media = Join-Path $src 'tools\media'
$work = Join-Path $Root "libvlc-$Version"; $cache = Join-Path $work 'cache'
function Step($m) { Write-Host "== $m" }
function Wsl-Path($p) { '/mnt/' + $p.Substring(0,1).ToLower() + $p.Substring(2).Replace('\','/') }

Step 'fetch, verify, compare, patch check'
$current = (Get-Content (Join-Path $media 'libvlc-runtime.json') -Raw | ConvertFrom-Json).current
& (Join-Path $media 'libvlc_update.ps1') -Version $Version -Work $work -OldVersion $current.version -Current (Join-Path $RuntimeStore $(if ($current.dir) { $current.dir } else { "libvlc-$($current.version)-x86" }))
if (-not $?) { throw 'libvlc_update.ps1 failed' }

Step 'prepare build tree'
foreach ($d in 'sources','patches','scripts','out','package') { New-Item -ItemType Directory -Force (Join-Path $work $d) | Out-Null }
Copy-Item (Join-Path $media 'libvlc-build\*.sh') (Join-Path $work 'scripts') -Force
Copy-Item (Join-Path $media 'libvlc-patches\*.patch') (Join-Path $work 'patches') -Force
$zip = "vlc-$Version-win32.zip"; $tar = "vlc-$Version.tar.xz"
foreach ($f in $zip, $tar) { Copy-Item (Join-Path $cache $f) (Join-Path $work "sources\$f") -Force }   # both verified against VideoLAN .sha256 by step 1
$sums = foreach ($f in $tar, $zip) { "$((Get-FileHash (Join-Path $work "sources\$f")).Hash.ToLower())  $f" }
[IO.File]::WriteAllText((Join-Path $work 'sources\SHA256SUMS'), (($sums -join "`n") + "`n"))

if (-not $SkipBuild) {
  Step "isolated build in WSL distro $Distro"
  $have = ((wsl -l -q) -replace "`0", '' | ForEach-Object { $_.Trim() }) -contains $Distro
  if (-not $have) {
    if (-not $Rootfs) { throw "WSL distro $Distro missing: pass -Rootfs (official Ubuntu 24.04 WSL rootfs, see tools/media/libvlc-build/README.md)" }
    if (-not (Get-FileHash $Rootfs).Hash.ToLower().StartsWith($RootfsSha256)) { throw 'rootfs SHA256 does not match the recorded value' }
    wsl --import $Distro (Join-Path $Root "wsl\$Distro") $Rootfs --version 2; if ($LASTEXITCODE) { throw 'wsl --import failed' }
  }
  $w = Wsl-Path $work
  foreach ($s in '00-env-packages.sh','10-source.sh','20-contribs.sh','30-build.sh') {
    Step $s
    wsl -d $Distro -u root -- env VLC_VERSION=$Version VLC_WORK=$w bash "$w/scripts/$s" 2>&1 | Tee-Object -FilePath (Join-Path $work "log-$s.txt") | Select-Object -Last 5
    if ($LASTEXITCODE) { throw "$s failed (log: $work\log-$s.txt)" }
  }
  wsl --terminate $Distro | Out-Null
}

Step 'verify rebuilt binaries'
python -I (Join-Path $media 'libvlc_build_verify.py') (Join-Path $work "sources\$zip") (Join-Path $work 'out\libvlccore.dll') (Join-Path $work 'out\libvpx_plugin.dll')
if ($LASTEXITCODE) { throw 'build verification failed' }

Step 'package candidate'
$pkgDir = Join-Path $work "package\vlc-$Version-vlcmodern-x86"
if (-not (Test-Path $pkgDir)) { python -I (Join-Path $media 'libvlc_assemble_candidate.py') (Join-Path $work "sources\$zip") (Join-Path $work 'out') (Join-Path $work 'package') $Version; if ($LASTEXITCODE) { throw 'packaging failed' } }

Step 'stage runtime'
$rt = if ($StageDir) { $StageDir } else { Join-Path $RuntimeStore "libvlc-$Version-x86" }
# Never overwrite a staged/pinned runtime (plugins.dat embeds plugin mtimes, so a re-stage changes tree_sha256).
if (Test-Path $rt) { throw "$rt already exists; move it aside first (it may be the pinned runtime of a slot)" }
New-Item -ItemType Directory -Force $rt | Out-Null
Copy-Item (Join-Path $pkgDir 'libvlc.dll'), (Join-Path $pkgDir 'libvlccore.dll') $rt -Force
robocopy (Join-Path $pkgDir 'plugins') (Join-Path $rt 'plugins') /MIR /NFL /NDL /NJH /NJS | Out-Null
Copy-Item (Join-Path $pkgDir 'COPYING.txt') (Join-Path $rt 'LibVLC-COPYING.txt') -Force
Copy-Item (Join-Path $pkgDir 'RUNTIME_PROVENANCE.json') $rt -Force
$dg = python -I (Join-Path $media 'runtime_tree.py') digest $rt | ConvertFrom-Json
Write-Host ("staged {0}: {1} files, tree {2}, libvlc {3}" -f $rt, $dg.files, $dg.tree_sha256, $dg.libvlc)

if ($Adopt) {
  Step 'adopt: libvlc-runtime.json + RuntimeComponents.pas'
  $pinPath = Join-Path $media 'libvlc-runtime.json'; $pin = Get-Content $pinPath -Raw | ConvertFrom-Json
  $pin.rollback = $pin.current
  $pin.current = [pscustomobject][ordered]@{ version = $Version; files = $dg.files; tree_sha256 = $dg.tree_sha256; libvlc = $dg.libvlc; libvlccore = $dg.libvlccore
    source = "official $zip + rebuilt libvlccore (tools/media/libvlc-patches) + libvpx_plugin + regenerated plugins.dat"
    package = "$(Split-Path $pkgDir -Leaf)"; recipe = 'tools/media/libvlc-build/README.md'; license = 'LGPL-2.1-or-later; source + patches must accompany the modified binaries' }
  $pin | ConvertTo-Json -Depth 4 | Set-Content $pinPath -Encoding utf8
  $rc = Join-Path $src 'src\core\RuntimeComponents.pas'; $t = [IO.File]::ReadAllText($rc)
  $t = [regex]::Replace($t, "BundledLibVLCDigest = '[0-9A-F]{64}'", "BundledLibVLCDigest = '$($dg.libvlc)'")
  $t = [regex]::Replace($t, "PluginsAsset = 'VLC-Modern-LibVLC3-[0-9A-F]{8}-x86-Plugins.zip'", "PluginsAsset = 'VLC-Modern-LibVLC3-$($dg.libvlc.Substring(0,8))-x86-Plugins.zip'")
  [IO.File]::WriteAllText($rc, $t)
  Write-Host 'Adopted. Next: re-test docs/ai/LIBVLC_ENGINE_GATES.json on the new runtime, commit, then tools\release.ps1 (rollback: -Runtime rollback).'
} else { Write-Host "Candidate staged. Test it, then rerun with -Adopt -SkipBuild." }
