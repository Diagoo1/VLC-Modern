# Fetch + verify + compare one official LibVLC version against the current runtime. Changes nothing; run by engine_update.ps1.
param(
  [Parameter(Mandatory)][string]$Version,
  [Parameter(Mandatory)][string]$Work,
  [Parameter(Mandatory)][string]$Current,
  [Parameter(Mandatory)][string]$OldVersion
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot; $src = Split-Path (Split-Path $here)
$cache = Join-Path $Work 'cache'; New-Item -ItemType Directory -Force $cache | Out-Null
if (-not (Test-Path (Join-Path $Current 'libvlc.dll'))) { throw "current runtime not found: $Current" }
# Download + verify (publisher .sha256; never executed)
foreach ($v in @($OldVersion, $Version | Select-Object -Unique)) { python -I (Join-Path $here 'libvlc_fetch.py') $v win32 $cache; if ($LASTEXITCODE) { throw "fetch $v failed" } }
# Compare: files, architecture, exported names used by the program
python -I (Join-Path $here 'libvlc_compare.py') (Join-Path $cache "vlc-$OldVersion-win32.zip") $Current (Join-Path $cache "vlc-$Version-win32.zip") (Join-Path $Work 'compare.json')
if ($LASTEXITCODE) { throw 'compare failed' }
$rt = Join-Path $Work 'rt-new'; New-Item -ItemType Directory -Force $rt | Out-Null
python -I -c "import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);[open(sys.argv[3]+'/'+n,'wb').write(z.read(sys.argv[2]+'/'+n)) for n in ('libvlc.dll','libvlccore.dll')]" (Join-Path $cache "vlc-$Version-win32.zip") "vlc-$Version" $rt
if ($LASTEXITCODE) { throw 'extract failed' }
python -I (Join-Path $here 'libvlc_bindings_check.py') $src $Current $rt
if ($LASTEXITCODE) { throw 'the new engine lacks functions the program calls' }
