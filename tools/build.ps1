[CmdletBinding()]
param(
    [ValidateSet('Win32','Win64')][string]$Platform = 'Win32',
    [string]$DelphiCompiler,
    [string]$ResourceCompiler,
    [switch]$UsePrecompiledResources,
    [switch]$RebuildResources,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
$projectRoot = [IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
$outputRelative = 'bin\' + $Platform
$dcuRelative = 'build\dcu\' + $Platform
$diagnosticsRelative = 'build\diagnostics\' + $Platform
if (-not $DelphiCompiler) { if ($Platform -eq 'Win64') { $DelphiCompiler = 'dcc64' } else { $DelphiCompiler = 'dcc32' } }
$resourceRoot = Join-Path $projectRoot 'res'
$resourceSource = Join-Path $resourceRoot 'VLCModern.rc'
$resourceOutput = Join-Path $resourceRoot 'VLCModern.res'
$sqliteSource = Join-Path $projectRoot 'runtime\sqlite\sqlite3.dll'
$sqliteHash = 'BCDD589D95BE8FF0FE38E3E610ED585D8BF6393AD69224E7EF6ADBBB9BF913E2'
$sqliteMachine = 0x14c
if ($Platform -eq 'Win64') {
    $sqliteSource = Join-Path $projectRoot 'runtime\sqlite\x64\sqlite3.dll'
    $sqliteHash = '4B59D3CDED9DC1608544160F3B4B10AC974C6AC0D6FFC23064E5F4C8DBD05AEA'
    $sqliteMachine = 0x8664
}

function Assert-SQLiteRuntime {
    if (-not (Test-Path -LiteralPath $sqliteSource -PathType Leaf)) { throw 'The pinned SQLite runtime for the selected architecture is missing.' }
    if ((Get-FileHash -LiteralPath $sqliteSource -Algorithm SHA256).Hash -ne $sqliteHash) { throw 'SQLite runtime hash mismatch.' }
    $data = [IO.File]::ReadAllBytes($sqliteSource)
    if ($data.Length -lt 256 -or $data[0] -ne 0x4d -or $data[1] -ne 0x5a) { throw 'Invalid SQLite PE image.' }
    $offset = [BitConverter]::ToInt32($data,0x3c)
    if ($offset -lt 0 -or $offset -gt $data.Length-24 -or [BitConverter]::ToUInt32($data,$offset) -ne 0x4550 -or
        [BitConverter]::ToUInt16($data,$offset+4) -ne $sqliteMachine) { throw 'SQLite PE architecture does not match the selected build.' }
}

function Assert-NativeRuntime {
    $nativeArchitecture = if ($Platform -eq 'Win64') { 'x64' } else { 'x86' }
    $nativeManifestPath = Join-Path $projectRoot 'runtime\native\NATIVE_PROVENANCE.json'
    if (-not (Test-Path -LiteralPath $nativeManifestPath -PathType Leaf)) { throw 'Native helper provenance is missing. Run native/build_native.py with the pinned toolchain.' }
    $nativeManifest = Get-Content -LiteralPath $nativeManifestPath -Raw | ConvertFrom-Json
    foreach ($name in @('MediaNative.dll','DecoderHost.exe')) {
        $relative = 'runtime/native/'+$nativeArchitecture+'/'+$name
        $entry = $nativeManifest.files.PSObject.Properties[$relative].Value
        $source = Join-Path $projectRoot $relative.Replace('/','\')
        if ($null -eq $entry -or -not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Native component missing from selected architecture.' }
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $entry.sha256 -or (Get-Item -LiteralPath $source).Length -ne $entry.bytes) { throw 'Native component pin mismatch.' }
        $image = [IO.File]::ReadAllBytes($source); $pe = [BitConverter]::ToInt32($image,0x3c)
        if ($pe -lt 64 -or $pe -gt $image.Length-24 -or [BitConverter]::ToUInt32($image,$pe) -ne 0x4550 -or [BitConverter]::ToUInt16($image,$pe+4) -ne $sqliteMachine) { throw 'Native component PE architecture mismatch.' }
    }
}

function Assert-PlayerExecutable([string]$Path) {
    $image = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Path).Path)
    if ($image.Length -lt 256 -or $image[0] -ne 0x4d -or $image[1] -ne 0x5a) { throw 'The compiler output is not a Windows PE executable.' }
    $pe = [BitConverter]::ToInt32($image,0x3c)
    if ($pe -lt 64 -or $pe -gt $image.Length-26 -or [BitConverter]::ToUInt32($image,$pe) -ne 0x4550) { throw 'The compiler output has an invalid PE header.' }
    $machine = [BitConverter]::ToUInt16($image,$pe+4)
    $optionalMagic = [BitConverter]::ToUInt16($image,$pe+24)
    $expectedMagic = if ($Platform -eq 'Win64') { 0x20b } else { 0x10b }
    if ($machine -ne $sqliteMachine -or $optionalMagic -ne $expectedMagic) {
        throw ('Compiler architecture mismatch: requested '+$Platform+', produced PE machine 0x'+$machine.ToString('x4')+'. Select the matching dcc32/dcc64 compiler.')
    }
}

# The supplied RES was parsed and compared with the supplied source assets.
# It embeds the Sidra Pro fonts and their licence.
# Never accept a different or stale RES merely because it exists.
$bundledResourceHash = '437FFADAF934972B137709CB1452C623B6199CA6D937B275236F14267624AC83'
$bundledInputHashes = @{
    'VLCModern.rc' = 'C2BF719309EFF3D3BA126ACE7540F8347784375D9E6A7B90E55F32DA73C57E45'
    'app_icon.ico' = 'E4D471DDA7EFE7B070D5E0154B0DB3C656DCC200A8AB10615378DF7923763C5F'
    'app_icon.png' = '238A81965DEAF37D638CB486C2C2D911571EEAE7524DEC56AC4E2B41FE2EFBF7'
    'splash_screen.jpg' = 'B1D428294F017D6C775F5B6787367655A8B3271377BEFE83399B0073F37D9A97'
    'VLCModern.manifest' = '35099777E1AE390DE61874F8ED1ABB2522CD7FD5FFD1FB8203090107E7FAE1DC'
    'preferences\tabPlayback.dfm' = 'BAD730172EAAA27B90DB6D7DFC36F04793E487FE954D8A09B22D3F42CDA51C06'
    'preferences\tabVideo.dfm' = '3ABFB00CAC306D2C85889814DE0591E8AF0D2533E70F8B7BC098B1ABE5595099'
    'preferences\tabAudio.dfm' = '37655B5DA4106F5AF5DAE651B90E844EC54499D8A8444EAD51F87708924F2D86'
    'preferences\tabSubtitles.dfm' = '5D435D04BCD68880F8E05A82CCC09D583400C0D5EBA557D9BCF7A59928F03549'
    'preferences\tabNetwork.dfm' = 'AA0F30FAEB122A76418A78589DD05727167DD236C45D46AEA325E52ABFEF59C8'
    'preferences\tabAssociations.dfm' = 'BA1936700950E06F87900D3E57B4372C251276AD1A3C1067CB7FC2C2C24D6250'
    'developer_avatar.jpg' = 'F1484290179700BBCC520EBA9BF92002E11F9FD620513CD6B7B685A5F2A1E133'
    '..\lang\en.json' = '6BE36A36FABA423F40A43EDA14C8FBCFD64060487137284143DA9132CE1AD7FE'
    '..\lang\ar.json' = '9889DCB2B941B3FA7B2AE1E4CE711AB69EE1F1618DA8CF72B64F1B845560BE0C'
    'fonts\SidraPro-OFL.txt' = 'A181D4E98A869249EE6B25AA11644EEA974DD7B99798738C7A1DE26A58D57ED8'
    '..\lang\fr.json' = '4A64EC27762EAC2AD7502994D2507F65F1C606201A097C7ACBF6D6EE740D2862'
    '..\lang\de.json' = 'ED84EF638EA48DFAF0EF8D22F3F87697683A79669CF05262CEE4C496AAADEECB'
    '..\lang\es.json' = '9FA849F4E5397F7EEA665E6383FD745B840623469160C0D84407C1F3D8EEB9C4'
    '..\lang\ru.json' = 'B446935CCDF59FF86DFC7F3F673D8539D701425486593265595E45544FAEFD41'
    '..\lang\it.json' = 'E9A4EB528EBE086905760155D3DACDD425F9420ADBB9FF27BEB00F4D1D2A213E'
    '..\lang\nl.json' = 'E6C1ACADB952EF8617A6D6DA0B1D8494C998B63D3281D4E725ED07F33ECE6132'
    '..\lang\zh_cn.json' = 'DE83E33D590F6360FF4502AF88450F68F4B89743AD365CDBB40DE124914B0056'
    '..\lang\ja.json' = '13851C9D824A614EE66E6006C0102D176B2159B9E86DB101D046F86830B9B792'
    '..\lang\ko.json' = '85D61488AD2AD697A6FBFC6403261B0D9F9086523276D460319311A21136CE76'
    '..\lang\pt.json' = 'E02E5AC0DE4CA2D68ABC6CDBC9C0BA0D9441B9D5AC7C6F8C6434822E4B8C5A08'
    '..\lang\tr.json' = '7A44350027AF405F89817F166C590896A40C6B19A282C8BBC10031593AD13919'
    '..\lang\uk.json' = 'BA97872CB550D0888E62480E0ED0338E24E675CEEF2DE1CC5D645F7D124A9539'
    'fonts\SidraPro-Regular.ttf' = '0793480E0F0785BF43B1B5206C8DAE99F8179047F846E777A5F4D466A5F912B5'
    'fonts\SidraPro-Bold.ttf' = '9FE7BC99ECA809FC0EFE7BF9E4842D3D3EAD57EDBA99F7B6F43B1FC896A968C8'
}
$optionalBundledInputs = @('fonts\SidraPro-Regular.ttf', 'fonts\SidraPro-Bold.ttf')

function Resolve-NativeCompiler([string]$Name) {
    if (Test-Path -LiteralPath $Name -PathType Leaf) {
        return (Resolve-Path -LiteralPath $Name).ProviderPath
    }
    $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $command) { return $command.Source }
    return $null
}

function Find-ResourceCompiler {
    if ($ResourceCompiler) {
        $explicit = Resolve-NativeCompiler $ResourceCompiler
        if (-not $explicit) { throw 'The explicitly selected resource compiler was not found.' }
        return $explicit
    }
    # RAD Studio puts its own rc.exe (different syntax, no /nologo) on PATH; only the Windows SDK compiler is valid here.
    $fromPath = Resolve-NativeCompiler 'rc.exe'
    if ($fromPath -and $fromPath -notmatch '\\Embarcadero\\') { return $fromPath }
    $roots = New-Object 'System.Collections.Generic.List[string]'
    foreach ($variable in @('WindowsSdkDir', 'WindowsSdkVerBinPath')) {
        $sdkValue = [Environment]::GetEnvironmentVariable($variable)
        if ($sdkValue) { $roots.Add($sdkValue) }
    }
    foreach ($variable in @('ProgramFiles(x86)', 'ProgramFiles')) {
        $programDirectory = [Environment]::GetEnvironmentVariable($variable)
        if ($programDirectory) {
            $roots.Add((Join-Path $programDirectory 'Windows Kits\10'))
            $roots.Add((Join-Path $programDirectory 'Windows Kits\8.1'))
        }
    }
    foreach ($key in @('HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots')) {
        if (Test-Path -LiteralPath $key) {
            foreach ($property in @('KitsRoot10', 'KitsRoot81')) {
                $sdkValue = $null
                try { $sdkValue = Get-ItemPropertyValue -LiteralPath $key -Name $property -ErrorAction Stop } catch { }
                if ($sdkValue) { $roots.Add([string]$sdkValue) }
            }
        }
    }
    foreach ($sdkRoot in ($roots | Select-Object -Unique)) {
        foreach ($binRoot in @($sdkRoot, (Join-Path $sdkRoot 'bin'))) {
            if (-not (Test-Path -LiteralPath $binRoot -PathType Container)) { continue }
            $versionFolders = @(Get-ChildItem -LiteralPath $binRoot -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\d+\.\d+' } | Sort-Object Name -Descending)
            $folders = @($versionFolders | ForEach-Object { $_.FullName }) + @($binRoot)
            foreach ($folder in $folders) {
                foreach ($architecture in @('x86', 'x64', 'arm64')) {
                    $candidate = Join-Path $folder ($architecture + '\rc.exe')
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
                }
            }
        }
    }
    return $null
}

function Assert-BundledResources {
    if (-not (Test-Path -LiteralPath $resourceOutput -PathType Leaf)) {
        throw 'Precompiled resources are absent. Restore both Sidra Pro TTF files and build with Windows SDK rc.exe.'
    }
    if ((Get-FileHash -LiteralPath $resourceOutput -Algorithm SHA256).Hash -ne $bundledResourceHash) {
        throw 'Precompiled resources differ from the audited bundle. Restore font sources and use -RebuildResources.'
    }
    foreach ($name in $bundledInputHashes.Keys) {
        $inputPath = Join-Path $resourceRoot $name
        if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
            if ($optionalBundledInputs -contains $name) { continue }
            throw "Required resource input is missing: $name"
        }
        if ((Get-FileHash -LiteralPath $inputPath -Algorithm SHA256).Hash -ne $bundledInputHashes[$name]) {
            throw "Resource input changed: $name. Restore the Sidra Pro font sources and use -RebuildResources; a stale bundled RES cannot be used."
        }
    }
}

if ($UsePrecompiledResources -and $RebuildResources) {
    throw 'Choose either -UsePrecompiledResources or -RebuildResources.'
}
if (-not (Test-Path -LiteralPath $resourceSource -PathType Leaf)) {
    throw 'res\VLCModern.rc is missing.'
}
$dependencies = @([regex]::Matches([IO.File]::ReadAllText($resourceSource), '(?m)^\s*\S+\s+(?:ICON|RCDATA|24)\s+"([^"]+)"') |
    ForEach-Object { $_.Groups[1].Value.Replace('\\', '\') })
$missing = @($dependencies | Where-Object { -not (Test-Path -LiteralPath (Join-Path $resourceRoot $_) -PathType Leaf) })
$rc = $null
if (-not $UsePrecompiledResources -and $missing.Count -eq 0) { $rc = Find-ResourceCompiler }
if ($RebuildResources -and $missing.Count -ne 0) {
    throw ('Resource rebuild cannot start. Missing inputs: ' + ($missing -join ', '))
}
if ($RebuildResources -and -not $rc) { throw 'Resource rebuild requires Windows SDK rc.exe (PATH, SDK installation or -ResourceCompiler).' }
$useBundled = $UsePrecompiledResources -or $missing.Count -ne 0 -or -not $rc
if ($useBundled) {
    Assert-BundledResources
    Write-Warning 'Using the verified bundled VLCModern.res, including its embedded Sidra Pro fonts. Resource sources are not being recompiled.'
}
if ($CheckOnly) {
    Assert-SQLiteRuntime
    Assert-NativeRuntime
    if ($useBundled) { Write-Output 'PASS resource preflight: audited bundled RES and source asset hashes match.' }
    else { Write-Output 'PASS resource preflight: all source assets and Windows SDK rc.exe are available.' }
    Write-Output 'No Delphi compilation or resource rebuild was performed (-CheckOnly).'
    Write-Output ('PASS SQLite preflight: pinned SHA-256 and '+$Platform+' PE architecture match.')
    Write-Output ('Target output: '+$outputRelative+'. Matching LibVLC 3 runtime/plugins must be installed separately.')
    Write-Output 'PASS native helpers: selected architecture, recorded SHA-256 and size. Runtime Windows tests were not run.'
    return
}
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'This build requires Windows and the matching Delphi compiler.' }
Assert-SQLiteRuntime
Assert-NativeRuntime
$dcc = Resolve-NativeCompiler $DelphiCompiler
if (-not $dcc) { throw 'The selected Delphi compiler was not found. Open a RAD Studio command prompt or pass -DelphiCompiler.' }
# A unique output directory guarantees the validation inspects this compiler
# invocation, never an older EXE left behind by a failed/misconfigured build.
$compileRelative = 'build\compile-'+$Platform+'-'+[guid]::NewGuid().ToString('N')
Push-Location $projectRoot
try {
    New-Item -ItemType Directory -Path $outputRelative, $dcuRelative, $diagnosticsRelative, $compileRelative -Force | Out-Null
    $resourceMode = 'verified-bundled'
    if (-not $useBundled) {
        $temporaryResource = Join-Path $projectRoot ('build\resources-' + [guid]::NewGuid().ToString('N') + '.res')
        Push-Location $resourceRoot
        try {
            & $rc /nologo /fo $temporaryResource 'VLCModern.rc'
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $temporaryResource -PathType Leaf)) { throw 'Resource build failed; the previous RES was retained.' }
            Move-Item -LiteralPath $temporaryResource -Destination $resourceOutput -Force
            $resourceMode = 'rebuilt'
        } finally {
            if (Test-Path -LiteralPath $temporaryResource) { Remove-Item -LiteralPath $temporaryResource -Force }
            Pop-Location
        }
    }
    [ordered]@{ mode = $resourceMode; sha256 = (Get-FileHash -LiteralPath $resourceOutput -Algorithm SHA256).Hash; missingSourceInputs = $missing } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $diagnosticsRelative 'resource-build.json') -Encoding UTF8
    & $dcc -B -GD '-$W+' '--peosversion:6.1' '--pesubsysversion:6.1' '-NSWinapi;System;System.Win;Vcl;Vcl.Imaging;Vcl.Touch;Vcl.Samples;Vcl.Shell' '-Isrc\core;src\ui;src\forms;res' '-Usrc\core;src\ui;src\forms;res' '-Rres' ('-E'+$compileRelative) ('-NU'+$dcuRelative) 'VLCModern.dpr'
    $compiledExecutable = Join-Path $compileRelative 'VLCModern.exe'
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $compiledExecutable -PathType Leaf)) { throw 'Player build failed.' }
    Assert-PlayerExecutable $compiledExecutable
    Move-Item -LiteralPath $compiledExecutable -Destination (Join-Path $outputRelative 'VLCModern.exe') -Force
    foreach ($compiledFile in Get-ChildItem -LiteralPath $compileRelative -File) {
        Move-Item -LiteralPath $compiledFile.FullName -Destination (Join-Path $diagnosticsRelative $compiledFile.Name) -Force
    }
    $sqliteDestination = Join-Path (Join-Path $projectRoot $outputRelative) 'runtime\sqlite'
    New-Item -ItemType Directory -Path $sqliteDestination -Force | Out-Null
    foreach ($name in @('sqlite3.dll','SQLITE_PROVENANCE.json','SQLITE_NOTICE.txt')) {
        Copy-Item -LiteralPath (Join-Path (Split-Path $sqliteSource -Parent) $name) -Destination (Join-Path $sqliteDestination $name) -Force
    }
    if ((Get-FileHash -LiteralPath (Join-Path $sqliteDestination 'sqlite3.dll') -Algorithm SHA256).Hash -ne $sqliteHash) {
        throw 'Copied SQLite runtime verification failed.'
    }
    $xzArchitecture = if ($Platform -eq 'Win64') { 'x64' } else { 'x86' }
    $xzSource = Join-Path $projectRoot ('runtime\xz\'+$xzArchitecture+'\iptvxz.dll')
    $xzHash = if ($Platform -eq 'Win64') { 'BA66240E9F6F472A4C4F399F2068E4674EFDE21285D9A0A7EB568377060FBE2D' } else { '37E9F564597806D444821E9B0ACD6EF4A9459281BC02D99EA60270E940385828' }
    if (-not (Test-Path -LiteralPath $xzSource -PathType Leaf) -or (Get-FileHash -LiteralPath $xzSource -Algorithm SHA256).Hash -ne $xzHash) { throw 'Selected XZ decoder pin mismatch.' }
    $xzDestination = Join-Path (Join-Path $projectRoot $outputRelative) 'runtime\xz'
    New-Item -ItemType Directory -Path $xzDestination -Force | Out-Null
    Copy-Item -LiteralPath $xzSource -Destination (Join-Path $xzDestination 'iptvxz.dll') -Force
    $nativeSource = Join-Path $projectRoot ('runtime\native\'+$xzArchitecture)
    $nativeDestination = Join-Path (Join-Path $projectRoot $outputRelative) 'runtime\native'
    New-Item -ItemType Directory -Path $nativeDestination -Force | Out-Null
    foreach ($name in @('MediaNative.dll','DecoderHost.exe')) {
        Copy-Item -LiteralPath (Join-Path $nativeSource $name) -Destination (Join-Path $nativeDestination $name) -Force
    }
    Copy-Item -LiteralPath (Join-Path $projectRoot 'runtime\native\NATIVE_PROVENANCE.json') -Destination $nativeDestination -Force
    Copy-Item -LiteralPath (Join-Path $projectRoot 'runtime\native\licenses') -Destination $nativeDestination -Recurse -Force
    $webSource = Join-Path $projectRoot 'clients\web'
    if (Test-Path -LiteralPath $webSource -PathType Container) {
        $webDestination = Join-Path (Join-Path $projectRoot $outputRelative) 'client'
        New-Item -ItemType Directory -Path $webDestination -Force | Out-Null
        foreach ($file in Get-ChildItem -LiteralPath $webSource -File -Recurse | Where-Object { $_.Name -notlike '*.test.*' }) {
            if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Web asset cannot be a reparse point.' }
            $relative = $file.FullName.Substring($webSource.Length).TrimStart('\')
            $destination = Join-Path $webDestination $relative
            New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
            Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
        }
    }
    & (Join-Path $PSScriptRoot 'organize-output.ps1') -OutputRelative $outputRelative -DiagnosticsRelative $diagnosticsRelative
    $hash = (Get-FileHash -LiteralPath (Join-Path $outputRelative 'VLCModern.exe') -Algorithm SHA256).Hash
    Set-Content -LiteralPath (Join-Path $diagnosticsRelative 'VLCModern.exe.sha256') -Value ($hash + '  VLCModern.exe') -Encoding ASCII
    Write-Output ('Built '+$outputRelative+'\VLCModern.exe; diagnostics: '+$diagnosticsRelative+'. Native Windows playback QA is still required.')
} finally {
    if (Test-Path -LiteralPath $compileRelative -PathType Container) { Remove-Item -LiteralPath $compileRelative -Recurse -Force }
    Pop-Location
}
