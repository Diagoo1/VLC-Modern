# Release assets for GitHub from a verified release stage (tools/release.ps1 output). Publishes nothing.
#   .\tools\publish-prep.ps1                       # newest stage of HEAD, Inno Setup from the default install
#   .\tools\publish-prep.ps1 -Stage <dir> -Iscc <path\ISCC.exe>
# Output (D:\VLCModern\Build\publish-v<ver>):
#   VLC-Modern-v<ver>-Portable-Full-Windows.zip / -Portable-Lite-   (root folder VLC-Modern\, BUILD_MANIFEST.json
#       with edition + per-file SHA-256: the in-app updater fetches only changed files from these ZIPs)
#   VLC-Modern-v<ver>-Setup-Full-Windows.exe / -Setup-Lite-        (Inno Setup; in-app update runs them silently)
#   VLC-Modern-LibVLC3-<libvlc8>-x86-Plugins.zip                  (components release: Lite plugin download)
#   SHA256SUMS.txt
[CmdletBinding()]
param(
  [string]$Stage,
  [string]$Out = 'D:\VLCModern\Build',
  [string]$Iscc
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$src = Split-Path $PSScriptRoot -Parent
$commit = (git -C $src rev-parse --short HEAD).Trim()
if (-not $Stage) {
  $Stage = Get-ChildItem $Out -Directory -Filter "VLCModern-Win32-$commit-*" | Where-Object { $_.Name -notlike '*-dirty' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
  if (-not $Stage) { throw "No release stage for HEAD $commit; run tools\release.ps1 first" }
}
$stageManifest = Get-Content (Join-Path $Stage 'BUILD_MANIFEST.json') -Raw | ConvertFrom-Json
$info = (Get-Item (Join-Path $Stage 'VLCModern.exe')).VersionInfo
$ver = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)"
if ($ver -eq '0.0.0' -or $info.FilePrivatePart -ne 0) { throw 'VLCModern.exe has no release version' }
# The stage must be exactly what release.ps1 verified (no files added or changed since).
foreach ($f in $stageManifest.files) {
  $p = Join-Path $Stage ($f.path.Replace('/', '\'))
  if (-not (Test-Path -LiteralPath $p) -or (Get-FileHash -LiteralPath $p).Hash -ne $f.sha256) { throw "stage differs from its manifest: $($f.path)" }
}
$pub = Join-Path $Out "publish-v$ver"
if (Test-Path $pub) { throw "$pub exists; move it aside first" }
$payload = Join-Path $pub 'payload'
function Step($m) { Write-Host "== $m" }

Step "payloads v$ver from $(Split-Path $Stage -Leaf)"
$full = Join-Path $payload 'Full\VLC-Modern'; $lite = Join-Path $payload 'Lite\VLC-Modern'
foreach ($f in $stageManifest.files) {
  foreach ($root in $full, $lite) {
    if ($root -eq $lite -and $f.path -like 'plugins/*') { continue }
    $dst = Join-Path $root ($f.path.Replace('/', '\')); New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
    Copy-Item -LiteralPath (Join-Path $Stage ($f.path.Replace('/', '\'))) $dst
  }
}
& (Join-Path $src 'installer\prepare-lite.ps1') -FullPlugins (Join-Path $full 'plugins') -LitePackage $lite
# Lite keeps only some plugins: give it its own plugin cache (otherwise LibVLC loads
# every plugin at each start). cache-gen must sit beside libvlccore.dll; it is removed.
$cacheGen = 'D:\VLCModern\Build\libvlc-3.0.24\out\vlc-cache-gen.exe'
if (-not (Test-Path $cacheGen)) { throw "vlc-cache-gen.exe not found: $cacheGen" }
$liteGen = Join-Path $lite 'vlc-cache-gen.exe'; Copy-Item $cacheGen $liteGen -Force
try { & $liteGen (Join-Path $lite 'plugins'); if ($LASTEXITCODE) { throw 'vlc-cache-gen failed (Lite)' } } finally { Remove-Item $liteGen -Force }

function Write-Manifest([string]$Root, [string]$Edition) {
  $files = Get-ChildItem $Root -Recurse -File | Where-Object Name -ne 'BUILD_MANIFEST.json' | ForEach-Object {
    [ordered]@{ path = $_.FullName.Substring($Root.Length + 1).Replace('\', '/'); bytes = $_.Length; sha256 = (Get-FileHash $_.FullName).Hash } }
  $m = [ordered]@{ name = "VLC-Modern-v$ver-$Edition"; version = $ver; edition = $Edition; status = $stageManifest.status
    open_gates = $stageManifest.open_gates; commit = $stageManifest.commit; built_utc = $stageManifest.built_utc
    exe = $stageManifest.exe; runtime = $stageManifest.runtime; files = @($files) }
  # UTF-8 without BOM: the updater compares this file byte for byte.
  [IO.File]::WriteAllText((Join-Path $Root 'BUILD_MANIFEST.json'), ($m | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding $false))
}
Write-Manifest $full 'Full'; Write-Manifest $lite 'Lite'

function New-Zip([string]$Zip, [string]$Root, [string]$Prefix, [hashtable]$Extra = @{}) {
  $z = [IO.Compression.ZipFile]::Open($Zip, 'Create')
  try {
    foreach ($f in Get-ChildItem $Root -Recurse -File -Force) {
      $name = $Prefix + $f.FullName.Substring($Root.Length + 1).Replace('\', '/')
      [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z, $f.FullName, $name, 'Optimal')
    }
    foreach ($k in $Extra.Keys) {
      $w = New-Object IO.StreamWriter(($z.CreateEntry($Prefix + $k, 'Optimal')).Open(), (New-Object Text.UTF8Encoding $false))
      try { $w.Write($Extra[$k]) } finally { $w.Dispose() }
    }
  } finally { $z.Dispose() }
}

Step 'portable ZIPs'
# Portable marker: settings, data and cache live beside VLCModern.exe (PlayerPaths.pas).
# ZIP only: not in the payload (Setup writes VLCModern.installed.ini instead) and not in
# BUILD_MANIFEST.json, so the in-app updater never adds or removes it on existing copies.
$portableMarker = @{ 'VLCModern.portable.ini' = "; VLC Modern portable mode: settings, data and cache are kept in this folder.`r`n; Delete this file to use the per-user Windows profile instead.`r`n" }
foreach ($e in 'Full', 'Lite') {
  New-Zip (Join-Path $pub "VLC-Modern-v$ver-Portable-$e-Windows.zip") (Join-Path $payload "$e\VLC-Modern") 'VLC-Modern/' $portableMarker
}

Step 'plugin component (Lite download)'
$libvlc = (Get-FileHash (Join-Path $full 'libvlc.dll')).Hash
$pluginsZip = "VLC-Modern-LibVLC3-$($libvlc.Substring(0,8))-x86-Plugins.zip"
$pinned = Select-String -Path (Join-Path $src 'src\core\RuntimeComponents.pas') -Pattern "PluginsAsset = '([^']+)'" | ForEach-Object { $_.Matches[0].Groups[1].Value }
if ($pinned -ne $pluginsZip) { throw "RuntimeComponents.pas pins $pinned but this runtime needs $pluginsZip" }
New-Zip (Join-Path $pub $pluginsZip) (Join-Path $full 'plugins') ''
$pluginsSha = (Get-FileHash (Join-Path $pub $pluginsZip)).Hash.ToLowerInvariant()
# Setup Lite downloads this asset and checks the pinned hash. Once it is on components-v1
# a rebuilt ZIP differs (plugins.dat), so pin the published file, not the new one.
$published = ((gh release view components-v1 -R Diagoo1/VLC-Modern --json assets | ConvertFrom-Json).assets | Where-Object name -eq $pluginsZip).digest
if ($LASTEXITCODE) { throw 'cannot read components-v1 (gh)' }
if ($published) { $pluginsSha = $published -replace '^sha256:', ''; Remove-Item -LiteralPath (Join-Path $pub $pluginsZip) }

Step 'installers'
if (-not $Iscc) {
  foreach ($c in "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") {
    if (Test-Path $c) { $Iscc = $c; break } }
}
if ($Iscc) {
  foreach ($e in 'Full', 'Lite') {
    $a = @("/DEdition=$e", "/DPayload=$(Join-Path $payload "$e\VLC-Modern")", "/DOutputPath=$pub", '/Q')
    if ($e -eq 'Lite') { $a += "/DPluginsArchive=$pluginsZip", "/DPluginsSHA=$pluginsSha" }
    & $Iscc @a (Join-Path $src 'installer\VLCModern.iss'); if ($LASTEXITCODE) { throw "Inno Setup failed for $e" }
  }
} else { Write-Warning 'Inno Setup 6 (ISCC.exe) not found: Setup EXEs were not built' }

Step 'checksums'
$sums = Get-ChildItem $pub -File | Where-Object Name -ne 'SHA256SUMS.txt' | Sort-Object Name | ForEach-Object { "$((Get-FileHash $_.FullName).Hash.ToLowerInvariant())  $($_.Name)" }
[IO.File]::WriteAllLines((Join-Path $pub 'SHA256SUMS.txt'), $sums)
Get-ChildItem $pub -File | ForEach-Object { [ordered]@{ file = $_.Name; MB = [math]::Round($_.Length / 1MB, 1) } } | ConvertTo-Json
