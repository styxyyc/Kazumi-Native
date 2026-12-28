param([Parameter(Mandatory)][string]$Source)
# Opt-in integration test. The MSI has a fresh UpgradeCode, per-user registry
# branch and private application/menu paths, including during automatic rollback.
$ErrorActionPreference = 'Stop'
$sourcePath = (Resolve-Path -LiteralPath $Source).Path
$test = [guid]::NewGuid()
$token = $test.ToString('N')
$base = Join-Path (Split-Path $PSScriptRoot) '.builds/msi'
$root = Join-Path $base "test-$token"
$registry = "HKCU:\Software\KazumiTest$token"
if ((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $registry)) { throw 'Test identity in use.' }
$executable = Join-Path ([Environment]::SystemDirectory) 'msiexec.exe'
$app = Join-Path $root '我的 应用\Kazumi Native'
$link = Join-Path $root "menu/Kazumi Test $token.lnk"
$old = Join-Path $root 'old'
$next = Join-Path $root 'new'

function Invoke-KazumiMsiTest([string]$Action,[string]$Package,[string]$Step,[bool]$ShouldFail = $false,[string]$Destination) {
    if ($Action -eq 'i') { $Package = (Resolve-Path -LiteralPath $Package).Path }
    $log = Join-Path $root "$Step.log"
    $arguments = '/{0} "{1}" /qn /norestart /L*v "{2}"' -f $Action,$Package,$log
    if ($Destination) { $arguments += ' INSTALLFOLDER="{0}"' -f $Destination }
    # Match the updater, which holds the package read-only through handoff.
    $stream = if ($Action -eq 'i') { [IO.File]::OpenRead($Package) }
    try {
        $process = Start-Process -FilePath $executable -WindowStyle Hidden -ArgumentList $arguments -Wait -PassThru
    } finally { if ($stream) { $stream.Dispose() } }
    if ($process.ExitCode -ne $(if ($ShouldFail) { 1603 } else { 0 })) {
        throw "$Step failed with exit code $($process.ExitCode). See $log"
    }
    if (Select-String -LiteralPath $log -Pattern '1: 1926 2:|Setting File Security failed for .*\.rbf' -Quiet) {
        throw "Windows Installer rollback security error during $Step. See $log"
    }
    Write-Output "Isolated Windows Installer $Step returned $($process.ExitCode) as expected."
}
function Assert-KazumiTestProduct([string]$Version) {
    $record = Get-ItemProperty -LiteralPath $registry
    $installer = New-Object -ComObject WindowsInstaller.Installer
    if ($installer.ProductState($record.Product) -ne 5 -or $installer.ProductInfo($record.Product,"VersionString") -ne $Version -or
        $record.Version -ne $Version -or $record.Location.TrimEnd('\') -ne $app -or
        !(Test-Path -LiteralPath $link) -or (Get-Content -LiteralPath "$app/revision.txt") -ne $Version -or
        !(Test-Path -LiteralPath "$app/test/$Version.txt") -or
        (Get-FileHash -LiteralPath "$app/Kazumi.exe").Hash -ne (Get-FileHash -LiteralPath "$sourcePath/Kazumi.exe").Hash) {
        throw "Unexpected installation at $Version"
    }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --installer-registration $token $Version
    if ($LASTEXITCODE) { throw 'Failed to recognize registered install path.' }
    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
    if ($shortcut.TargetPath -ne (Join-Path $app 'Kazumi.exe')) { throw 'Invalid Start menu target.' }
}
$passed = $false
try {
    Write-Output "Testing isolated installation $token"
    foreach ($item in @(@($old, '1.0.1'), @($next, '1.0.2'))) {
        $folder,$version = $item
        [void][IO.Directory]::CreateDirectory("$folder/test")
        Copy-Item -LiteralPath "$sourcePath/Kazumi.exe" -Destination $folder
        $version | Set-Content -LiteralPath "$folder/revision.txt" -Encoding utf8NoBOM
        $version | Set-Content -LiteralPath "$folder/test/$version.txt" -Encoding utf8NoBOM
        & "$PSScriptRoot/Build-Msi.ps1" -Source $folder -Version $version -TestIdentity $test -NoRestore
    }
    Invoke-KazumiMsiTest i "$old.msi" 'reject-occupied' $true $old
    if ((Test-Path -LiteralPath $registry) -or (Test-Path -LiteralPath $link)) { throw 'Unexpected install over occupied directory.' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wizard-dark $token
    if ($LASTEXITCODE -or (Test-Path -LiteralPath $registry)) { throw 'Dark wizard cancel failed.' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wizard $token
    if ($LASTEXITCODE -or (Test-Path -LiteralPath $registry)) { throw 'Wizard cancel or identity isolation failed.' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wizard-install $token
    if ($LASTEXITCODE) { throw 'Interactive installer did not finish.' }
    Assert-KazumiTestProduct '1.0.1'
    [IO.File]::Delete("$app/test/1.0.1.txt")
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wizard-repair $token
    if ($LASTEXITCODE) { throw 'Repair wizard did not finish.' }
    Assert-KazumiTestProduct '1.0.1'
    'untouched' | Set-Content -LiteralPath "$app/unmanaged.txt"
    # Block the incoming file with a temporary directory. The older product must
    # remain registered, with the original files, even after a failed copy.
    [void][IO.Directory]::CreateDirectory("$app/test/1.0.2.txt")
    Invoke-KazumiMsiTest i "$next.msi" 'rollback' $true
    Assert-KazumiTestProduct '1.0.1'
    if (!(Select-String -LiteralPath "$root/rollback.log" -SimpleMatch '1.0.2.txt' -Quiet)) { throw 'Failure did not exercise blocked file.' }
    [IO.Directory]::Delete("$app/test/1.0.2.txt")
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wizard-upgrade $token
    if ($LASTEXITCODE) { throw 'Upgrade wizard did not finish.' }
    Assert-KazumiTestProduct '1.0.2'
    if (Test-Path -LiteralPath "$app/test/1.0.1.txt") { throw 'Superseded file retained' }
    Invoke-KazumiMsiTest i "$old.msi" 'reject-downgrade' $true
    Assert-KazumiTestProduct '1.0.2'
    Invoke-KazumiMsiTest x (Get-ItemProperty -LiteralPath $registry).Product 'uninstall-custom'
    if ((Test-Path -LiteralPath $registry) -or (Test-Path -LiteralPath $link) -or
        (Test-Path -LiteralPath "$app/Kazumi.exe") -or (Get-Content -LiteralPath "$app/unmanaged.txt") -ne 'untouched') {
        throw 'Custom uninstall lost unrelated files or left product files.'
    }
    # A separate quiet installation must remember the specified folder without any UI.
    [IO.File]::Delete("$app/unmanaged.txt")
    Invoke-KazumiMsiTest i "$old.msi" 'custom-quiet' $false $app
    Assert-KazumiTestProduct '1.0.1'
    'untouched' | Set-Content -LiteralPath "$app/unmanaged.txt"
    Invoke-KazumiMsiTest i "$next.msi" 'upgrade-quiet'
    Assert-KazumiTestProduct '1.0.2'
    $passed = $true
} finally {
    if (Test-Path -LiteralPath $registry) {
        $product = (Get-ItemProperty -LiteralPath $registry).Product
        if ($product -notmatch '^\{[0-9a-f-]{36}\}$') { throw 'Unexpected test product identity.' }
        Invoke-KazumiMsiTest x $product 'uninstall'
    }
    if ($passed) {
        if ((Test-Path -LiteralPath $registry) -or (Test-Path -LiteralPath $link) -or
            (Test-Path -LiteralPath "$app/Kazumi.exe") -or (Get-Content -LiteralPath "$app/unmanaged.txt") -ne 'untouched') {
            throw 'Test cleanup or non-product file preservation failed.'
        }
        $resolved = (Resolve-Path -LiteralPath $root).Path
        if ($resolved -ne $root -or [IO.Path]::GetDirectoryName($resolved) -ne $base -or
            [IO.Path]::GetFileName($resolved) -ne "test-$token" -or (Get-Item -LiteralPath $resolved).LinkType) {
            throw 'Invalid test location'
        }
        Remove-Item -LiteralPath $resolved -Recurse -Force
        Write-Output 'Windows Installer rollback, major upgrade, downgrade protection and unrelated file preservation passed.'
    }
}
