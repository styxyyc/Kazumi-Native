param([switch]$Online, [switch]$Background, [switch]$Stress, [switch]$Installer)
$ErrorActionPreference = 'Stop'
$os = [Environment]::OSVersion.Version
$arch = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture
Write-Output "Windows $os / $arch"
if (!$IsWindows -or $os.Build -lt 22000 -or $arch -ne 'X64' -or
    (Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\ProductOptions' ProductType) -ne 'WinNT') {
    throw 'This test requires a Windows 11 x64 desktop. For Windows 10 use ./verify.ps1 -Recovery.'
}
if (![Environment]::UserInteractive) { throw 'An interactive desktop is required.' }
& "$PSScriptRoot/verify.ps1" -Recovery -Online:$Online -Background:$Background -Stress:$Stress -Installer:$Installer
Write-Output 'Automated checks passed. Record manual window and display checks in docs/WINDOWS11.md.'
