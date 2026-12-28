param([Parameter(Mandatory)][string]$Source)
# Use a private product family, registry key and per-user folder, never the live install.
$ErrorActionPreference = 'Stop'
$id = [guid]::NewGuid()
$token = $id.ToString('N')
$work = Join-Path (Split-Path $PSScriptRoot) ".builds/msi/test-$token"
$location = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "KazumiInstallerTest-$token"
$key = "HKCU:\Software\KazumiTest$token"
if ((Test-Path $work) -or (Test-Path $location) -or (Test-Path $key)) { throw 'Identity in use' }
[void][IO.Directory]::CreateDirectory($work)
$msi = Join-Path $work 'rollback.msi'
$version = ([xml](Get-Content -Raw (Join-Path $PSScriptRoot '../Directory.Build.props'))).Project.PropertyGroup.Version
& "$PSScriptRoot/Build-Msi.ps1" -Source $Source -Version $version -TestIdentity $id -TestInLocalAppData -OutputFile $msi -NoRestore
function Invoke-KazumiRollbackCheck([string]$step) {
    $log = Join-Path $work "$step.log"
    $argsLine = '/{0} "{1}" /qn /norestart /L*v "{2}"' -f $step,$msi,$log
    $process = Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'msiexec.exe') -ArgumentList $argsLine -WindowStyle Hidden -Wait -PassThru
    if ($process.ExitCode -ne 0 -or !(Test-Path $log) -or
        (Select-String -LiteralPath $log -Pattern '1: 1926 2:|Setting File Security failed for .*\.rbf' -Quiet)) {
        throw "Installer process or rollback security failure. See $log"
    }
}
try {
    Invoke-KazumiRollbackCheck i
    $installed = Join-Path $location 'app'
    if ((Get-ItemProperty $key).Location.TrimEnd('\') -ne $installed) {throw 'Unexpected location'}
    $files = @(Get-ChildItem -LiteralPath $Source -Recurse -File | Where-Object Name -ne 'Kazumi.portable')
    foreach ($item in $files) {
        $target = Join-Path $installed ([IO.Path]::GetRelativePath((Resolve-Path $Source).Path,$item.FullName))
        if ((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $item.FullName).Hash) {throw 'Payload mismatch'}
    }
} finally {
    if (Test-Path $key) { Invoke-KazumiRollbackCheck x }
}
if ((Test-Path $key) -or (Test-Path "$location/app/Kazumi.exe")) {throw 'Uninstall incomplete'}
Write-Output "Installed and removed $($files.Count) files without MSI 1926. Logs: $work"
