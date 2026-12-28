param(
    [Parameter(Mandatory)][string]$Source,
    [ValidateSet('Application','Interface','Installer','Verify')][string]$Action = 'Verify',
    [string]$Thumbprint,
    [string]$TimestampServer
)
$ErrorActionPreference = 'Stop'
$targets = switch ($Action) {
    'Application' { 'Kazumi.exe','Kazumi.dll','Kazumi.Core.dll' }
    'Interface'   { 'KazumiWizard.dll','KazumiDirectory.dll' }
    'Installer'   { 'Kazumi-Setup.msi' }
    'Verify'      { 'Kazumi.exe','Kazumi.dll','Kazumi.Core.dll','Kazumi-Setup.msi' }
}
if ($Thumbprint -and $Thumbprint -notmatch '^[0-9A-Fa-f]{40}$') { throw 'Invalid signing certificate thumbprint.' }
if ($Action -ne 'Verify') {
    if (!$Thumbprint) { throw 'An explicit CurrentUser code-signing certificate is required.' }
    $server = [uri]$TimestampServer
    if (!$server.IsAbsoluteUri -or $server.Scheme -ne 'https' -or $server.UserInfo -or $server.Fragment) {
        throw 'Provide a trusted HTTPS RFC 3161 timestamp service without credentials.'
    }
    $cert = Get-ChildItem -Path Cert:\CurrentUser\My -CodeSigningCert |
        Where-Object { $_.Thumbprint -eq $Thumbprint -and $_.HasPrivateKey -and $_.NotBefore -le [DateTime]::Now -and $_.NotAfter -gt [DateTime]::Now }
    if (!$cert -or !$cert.Verify()) { throw 'Usable trusted signing certificate not found.' }
}
$bin = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Windows Kits/10/bin'
$tool = Get-ChildItem -LiteralPath $bin -Directory | Where-Object { $_.Name -match '^10\.0\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | ForEach-Object { Join-Path $_.FullName 'x64/signtool.exe' } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (!$tool) { throw 'Windows SDK SignTool is required for signed builds.' }
foreach ($name in $targets) {
    $path = if ($name -eq 'Kazumi-Setup.msi') { "$Source.msi" } else { Join-Path $Source $name }
    $item = Get-Item -LiteralPath $path
    if ($item.LinkType) { throw "Cannot sign or verify a linked file: $name" }
    if ($Action -ne 'Verify') {
        & $tool sign /sha1 $Thumbprint /s My /fd SHA256 /tr $server.AbsoluteUri /td SHA256 /d 'Kazumi Native' $item.FullName
        if ($LASTEXITCODE) { throw "Signing failed for $name." }
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $item.FullName
    if ($signature.Status -ne 'Valid' -or !$signature.TimeStamperCertificate) { throw "Missing trusted timestamped signature: $name" }
    if (!$Thumbprint) { $Thumbprint = $signature.SignerCertificate.Thumbprint }
    if ($signature.SignerCertificate.Thumbprint -ne $Thumbprint) { throw "Unexpected signer: $name" }
    & $tool verify /pa /all /tw $item.FullName
    if ($LASTEXITCODE) { throw "Authenticode verification failed for $name." }
}
Write-Output "Verified timestamped application signatures ($Action)."
