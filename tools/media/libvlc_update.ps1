# LibVLC upstream update pipeline (local, never auto-approves):
#   Download -> Verify -> Compare -> Apply Local Patches -> Build -> Test -> Approve
# Usage: .\libvlc_update.ps1 -Version 3.0.24 -Work D:\work\libvlc-3.0.24 [-Current <app dir with libvlc.dll>] [-OldVersion 3.0.20]
# Steps 1-3 and the patch check are automatic. Build needs an i686-w64-mingw32 toolchain (see docs/ai/LIBVLC_UPSTREAM.md).
param(
  [Parameter(Mandatory)][string]$Version,
  [Parameter(Mandatory)][string]$Work,
  [string]$Current = (Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'bin\Win32'),
  [string]$OldVersion = '3.0.20',
  [string]$Platform = 'win32'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot; $src = Split-Path (Split-Path $here)
$cache = Join-Path $Work 'cache'; New-Item -ItemType Directory -Force $cache | Out-Null
# 1-2 Download + Verify (publisher .sha256; never executed)
foreach ($v in $OldVersion, $Version) { python -I (Join-Path $here 'libvlc_fetch.py') $v $Platform $cache; if ($LASTEXITCODE) { throw "fetch $v failed" } }
# 3 Compare: binaries (current vs official old vs new), exports/ABI, Delphi bindings
python -I (Join-Path $here 'libvlc_compare.py') (Join-Path $cache "vlc-$OldVersion-$Platform.zip") $Current (Join-Path $cache "vlc-$Version-$Platform.zip") (Join-Path $Work 'compare.json')
if ($LASTEXITCODE) { throw 'compare failed' }
if (-not (Test-Path (Join-Path $Current 'libvlc.dll'))) { throw "current runtime not found: $Current" }
$rt = Join-Path $Work 'rt-new'; New-Item -ItemType Directory -Force $rt | Out-Null
python -I -c "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);[open(sys.argv[3]+'/'+n,'wb').write(z.read(sys.argv[2]+'/'+n)) for n in ('libvlc.dll','libvlccore.dll')]" (Join-Path $cache "vlc-$Version-$Platform.zip") "vlc-$Version" $rt
python -I (Join-Path $here 'libvlc_bindings_check.py') $src $Current $rt
if ($LASTEXITCODE) { throw 'Delphi bindings check failed' }
# 4 Local patches: verify each still applies to the new upstream source
$patches = Get-ChildItem (Join-Path $here 'libvlc-patches') -Filter *.patch
$files = @($patches | ForEach-Object { (Select-String $_.FullName -Pattern '^\+\+\+ b/(.+)$').Matches.Groups[1].Value } | Sort-Object -Unique)   # array, never splat a single string (PowerShell splits it into chars)
python -I (Join-Path $here 'libvlc_source_extract.py') $Version $cache (Join-Path $Work 'src') $files
if ($LASTEXITCODE) { throw "source fetch/extract $Version failed" }
foreach ($p in $patches) {
  git -C (Join-Path $Work "src\$Version") init -q 2>$null
  git -C (Join-Path $Work "src\$Version") apply --check $p.FullName
  if ($LASTEXITCODE) { throw "Local patch no longer applies: $($p.Name) - port it manually before building" }
  Write-Host "patch applies: $($p.Name)"
}
# 5 Build: tools/media/libvlc-build/README.md (dedicated WSL distro VLCModernBuild, scripts 00/10/20/30) -> libvlccore + libvpx_plugin,
#    then libvlc_build_verify.py and libvlc_assemble_candidate.py (official zip + 2 rebuilt files + regenerated plugins.dat).
# 6 Test: candidate package + affected gates only (docs/ai/LIBVLC_ENGINE_GATES.json), original RUN files:
#    qa\video\RUN_CONVERSION_QA.ps1 -RuntimeDirectory <candidate>; qa\seek_preview_frames; FirstFrameProbe / HandleCycleProbe /
#    EventTraceProbe (tools/media); isolated UI runs (tools/ai/isolated_desktop.py); handle diagnostic (tools/ai/handle_types.py)
# 7 Approve: owner decision after all affected gates PASS. Rollback = keep the previous runtime folder/package untouched.
Write-Host 'Automatic steps done. Next: build (tools/media/libvlc-build/README.md), verify, assemble candidate, test affected gates.'
