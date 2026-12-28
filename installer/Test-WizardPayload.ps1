param([Parameter(Mandatory)][string]$Source)
# Use the complete payload: a three-file fixture can finish before a user can
# cancel. The generated package never shares the installed product's identity.
$ErrorActionPreference = 'Stop'
$sourcePath = (Resolve-Path -LiteralPath $Source).Path
$version = ([xml](Get-Content -Raw -LiteralPath 'Directory.Build.props')).Project.PropertyGroup.Version
$identity = [guid]::NewGuid()
$token = $identity.ToString('N')
$base = Join-Path (Split-Path $PSScriptRoot) '.builds/msi'
$root = Join-Path $base "test-$token"
$key = "HKCU:\Software\KazumiTest$token"
if ((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $key)) { throw 'Test identity in use.' }
[void][IO.Directory]::CreateDirectory($root)
$msi = Join-Path $root 'old.msi'
& "$PSScriptRoot/Build-Msi.ps1" -Source $sourcePath -Version $version -TestIdentity $identity -OutputFile $msi -NoRestore
$app = Join-Path $root '我的 应用\Kazumi Native'
$passed = $false
try {
    foreach ($case in '--wizard-interrupt','--wizard-dark','--wizard','--wizard-install') {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- $case $token
        if ($LASTEXITCODE) { throw "Full installer test $case failed at $root" }
        if ($case -ne '--wizard-install' -and (Test-Path -LiteralPath $key)) { throw 'Cancelled product still registered.' }
    }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --installer-registration $token $version
    if ($LASTEXITCODE) { throw 'Installed location detection failed.' }
    $entries = @(Get-Content -LiteralPath "$sourcePath/Kazumi.portable" | Select-Object -Skip 1)
    if (@(Get-ChildItem -LiteralPath $app -Recurse -File).Count -ne $entries.Count) { throw 'Installed file count mismatch.' }
    foreach ($relative in $entries) {
        if ((Get-FileHash -LiteralPath (Join-Path $app $relative)).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $sourcePath $relative)).Hash) { throw "Mismatch at $relative" }
    }
    Write-Output "Installed and verified $($entries.Count) files in a custom directory."
    $passed = $true
} finally {
    if (Test-Path -LiteralPath $key) {
        $product = (Get-ItemProperty -LiteralPath $key).Product
        if ($product -notmatch '^\{[0-9a-f-]{36}\}$') { throw 'Unexpected test product identity.' }
        $exe = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
        $remove = Start-Process -FilePath $exe -WindowStyle Hidden -ArgumentList "/x $product /qn /norestart" -Wait -PassThru
        if ($remove.ExitCode -or (Test-Path -LiteralPath $key) -or (Test-Path -LiteralPath "$app/Kazumi.exe")) {
            throw 'Test product uninstall failed.'
        }
    }
    if ($passed) {
        $resolved = (Resolve-Path -LiteralPath $root).Path
        if ($resolved -ne $root -or [IO.Path]::GetDirectoryName($resolved) -ne $base -or
            [IO.Path]::GetFileName($resolved) -ne "test-$token" -or (Get-Item -LiteralPath $resolved).LinkType) {
            throw 'Invalid test location'
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
