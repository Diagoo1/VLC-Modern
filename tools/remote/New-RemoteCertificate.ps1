param(
    [Parameter(Mandatory=$true)][string]$Address,
    [string]$OutputDirectory = (Join-Path $env:LOCALAPPDATA 'VLCModern\RemoteCertificates'),
    [int]$ValidDays = 365
)
$ErrorActionPreference = 'Stop'
$parsedAddress = $null
if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$parsedAddress) -or
    $parsedAddress.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
    throw 'Use the exact local IPv4 address clients will connect to.'
}
$bytes = $parsedAddress.GetAddressBytes()
$privateAddress = $bytes[0] -eq 10 -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or
    ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or $Address -eq '127.0.0.1'
if (-not $privateAddress -or $ValidDays -lt 1 -or $ValidDays -gt 730) { throw 'Invalid private address or validity period.' }

# CertEnroll is a Windows component available on Windows 7. This creates a
# nonexportable CURRENT-USER key and installs no root trust or firewall rule.
$key = New-Object -ComObject X509Enrollment.CX509PrivateKey
$key.ProviderName = 'Microsoft Enhanced RSA and AES Cryptographic Provider'
$key.MachineContext = $false
$key.KeySpec = 1
$key.Length = 2048
$key.ExportPolicy = 0
$key.Create()
$name = New-Object -ComObject X509Enrollment.CX500DistinguishedName
$name.Encode(('CN=' + $Address), 0)
$request = New-Object -ComObject X509Enrollment.CX509CertificateRequestCertificate
$request.InitializeFromPrivateKey(1, $key, '')
$request.Subject = $name
$request.Issuer = $name
$request.NotBefore = (Get-Date).AddMinutes(-5)
$request.NotAfter = (Get-Date).AddDays($ValidDays)
$algorithm = New-Object -ComObject X509Enrollment.CObjectId
$algorithm.InitializeFromAlgorithmName(1, 0, 0, 'SHA256')
$request.HashAlgorithm = $algorithm
$ipName = New-Object -ComObject X509Enrollment.CAlternativeName
$ipName.InitializeFromRawData(8, 1, [Convert]::ToBase64String($bytes))
$names = New-Object -ComObject X509Enrollment.CAlternativeNames
$names.Add($ipName)
$san = New-Object -ComObject X509Enrollment.CX509ExtensionAlternativeNames
$san.InitializeEncode($names)
$request.X509Extensions.Add($san)
$serverAuth = New-Object -ComObject X509Enrollment.CObjectId
$serverAuth.InitializeFromValue('1.3.6.1.5.5.7.3.1')
$usages = New-Object -ComObject X509Enrollment.CObjectIds
$usages.Add($serverAuth)
$eku = New-Object -ComObject X509Enrollment.CX509ExtensionEnhancedKeyUsage
$eku.InitializeEncode($usages)
$request.X509Extensions.Add($eku)
$request.Encode()
$enrollment = New-Object -ComObject X509Enrollment.CX509Enrollment
$enrollment.InitializeFromRequest($request)
$response = $enrollment.CreateRequest(1)
$enrollment.InstallResponse(2, $response, 1, '')
$certificateBytes = [Convert]::FromBase64String($enrollment.Certificate(1))
$certificate = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 -ArgumentList @(,$certificateBytes)
$directory = [IO.Path]::GetFullPath($OutputDirectory)
[IO.Directory]::CreateDirectory($directory) | Out-Null
$publicPath = Join-Path $directory ($certificate.Thumbprint + '.cer')
if ([IO.File]::Exists($publicPath)) { throw 'Refusing to overwrite an existing certificate export.' }
[IO.File]::WriteAllBytes($publicPath, $certificateBytes)
Write-Output ('Thumbprint: ' + $certificate.Thumbprint)
Write-Output ('Address: https://' + $Address + ':8443/')
Write-Output ('Public certificate: ' + $publicPath)
Write-Output 'Select HTTPS in the player and paste this thumbprint. Trust the public certificate on your own clients after checking the fingerprint. The private key stays in this Windows user profile.'
