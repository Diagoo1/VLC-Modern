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
# It contains both Cairo fonts, which are absent as separate TTF source files.
# Never accept a different or stale RES merely because it exists.
$bundledResourceHash = 'C4FB8A46D7460AE7CA8A0679B4FDF82192F683D8A8DE9579C0232878F17C0E4F'
$bundledInputHashes = @{
    'VLCModern.rc' = '70A91E8EBAD2E44690CA0444725A27A27B568B807B237297D6D0DFD19ADB636B'
    'app_icon.ico' = 'E4D471DDA7EFE7B070D5E0154B0DB3C656DCC200A8AB10615378DF7923763C5F'
    'app_icon.png' = '238A81965DEAF37D638CB486C2C2D911571EEAE7524DEC56AC4E2B41FE2EFBF7'
    'splash_screen.png' = '99899F7D6885371859843115E42C308766D175595B5144FAE9F980D106D7AFB6'
    'VLCModern.manifest' = '35099777E1AE390DE61874F8ED1ABB2522CD7FD5FFD1FB8203090107E7FAE1DC'
    'preferences\tabPlayback.dfm' = '483F5BC6C15B9F5E5576455B3B5671F45E65040ABD1C3EEA1AA61C3E21700CA0'
    'preferences\tabVideo.dfm' = 'C88DC7F65F6710DF1327CC26CE26B413ED9541FE27F32F774E1F920F972D164A'
    'preferences\tabAudio.dfm' = '77E8CDFCE074BA1A7FF9C073F26DD9C9AC1F0B1B60C8D677D4A6DE2A7F35E7DC'
    'preferences\tabSubtitles.dfm' = '3CC345DF3EF966D6396C7E820592B68C65E8A1271814299F65D96E2CFF86FB61'
    'preferences\tabNetwork.dfm' = '5CDC394B04A08457B463EFC14F98D840A75661D070A8A56BFE43DCCFFA0C74F6'
    'preferences\tabAssociations.dfm' = 'BA1936700950E06F87900D3E57B4372C251276AD1A3C1067CB7FC2C2C24D6250'
    'developer_avatar.jpg' = 'CF7B0AFB59A4ED14C325800E5312FE5764C5E8E9E7AC030F64AE858A1E74FBDA'
    '..\lang\en.json' = '239347D0945BEBE475FBD26330F5B83BAD5D1AAE37E4DCA6BF957E8288AA055E'
    '..\lang\ar.json' = 'D1DCC51F8A3D3B763D296B3675D9E69882432BFD2BAF467EB6D91E633C307CFE'
    'fonts\Cairo-OFL.txt' = 'A4554E1799D42E1405924B61EB0E0722AE1623B1F1F07F995348F96C496362A9'
    '..\lang\fr.json' = '7E1FAA1CF938365E25DD1900423D83EB1C29C36C623B7571F77F450E65C1C0B0'
    '..\lang\de.json' = '26977E7C05B19A95D0E39B83137E5D4A880CDA067755FB894487D96146CC25AC'
    '..\lang\es.json' = '35051C00311B5E9FA7DFF78E19079422A44B0D87DC8518E49D95B58B937AE41A'
    '..\lang\ru.json' = '4F6C8340437105C3D120008A31D0601151D334D1C8D7556F783C2FEAA68F573F'
    '..\lang\it.json' = '7E353052B6A131F9580EE9D54FA97DFB3D2AC72DB7DE919F5F4701894D88D14A'
    '..\lang\nl.json' = 'AC35880FB8284A066DFA34D2E06AEB9E41E993603A61B5F956D9BC5468CD2064'
    '..\lang\zh_cn.json' = '77C1DE2E110ED4CED451850E8E246B23DC4AFB19BC7354A8B36EAC28A37B5FE9'
    '..\lang\ja.json' = '2501250675FC8CBD43E2FF76713FB5C5FC83FD39B1E096A42B8212C4D0DDF042'
    '..\lang\ko.json' = 'FE6D39F55997AA220F2182F596BE1E70F72CFD852E6C8C898E519BBDF6F6E926'
    '..\lang\pt.json' = '66C42B2531B95E12D4269236CAA4164969AF4D8FB8EF9734E7022A1B045FCD21'
    '..\lang\tr.json' = '3A334FEA150160FB1BD7F9E95EBBDD84002ABB5F0BE69E798F97E13A45714184'
    '..\lang\uk.json' = '0B27E67CF977E1235E33FDE8021D533ECB4EA630B41C9D2D8FE9F031D7CFF61E'
    'fonts\Cairo-Regular.ttf' = '44786A38E27C58262CBD65341BEDA4FA4F6C7085EC42E830B35BA1AE37807030'
    'fonts\Cairo-Bold.ttf' = 'A0E58D71B85B15902EA87914D8E31A6D22DA48AC2DB70213DCFD1A7DAD3F198A'
}
$optionalBundledInputs = @('fonts\Cairo-Regular.ttf', 'fonts\Cairo-Bold.ttf')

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
        throw 'Precompiled resources are absent. Restore both Cairo TTF files and build with Windows SDK rc.exe.'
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
            throw "Resource input changed: $name. Restore the Cairo font sources and use -RebuildResources; a stale bundled RES cannot be used."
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
    Write-Warning 'Using the verified bundled VLCModern.res, including its embedded Cairo fonts. Resource sources are not being recompiled.'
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
