param([Parameter(Mandatory)][string]$OutputDirectory)
# The DLL runs in Windows Installer, before the app's .NET runtime is installed.
# Link the C++ runtime statically and depend only on Windows system libraries.
$ErrorActionPreference = 'Stop'
$vswhere = Join-Path (${env:ProgramFiles(x86)}) 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = & $vswhere -latest -prerelease -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Install Visual Studio Build Tools with Desktop development with C++ (x64).' }
$tools = Get-ChildItem -LiteralPath "$vs/VC/Tools/MSVC" -Directory | Sort-Object { [version]$_.Name } -Descending |
    Where-Object { Test-Path -LiteralPath "$($_.FullName)/bin/Hostx64/x64/cl.exe" } | Select-Object -First 1 -ExpandProperty FullName
$kits = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots').KitsRoot10
$sdk = Get-ChildItem -LiteralPath "$kits/Include" -Directory | Where-Object { $_.Name -match '^10\.0\.\d+\.\d+$' } |
    Sort-Object { [version]$_.Name } -Descending | Where-Object {
        (Test-Path -LiteralPath "$kits/bin/$($_.Name)/x64/rc.exe") -and (Test-Path -LiteralPath "$kits/Lib/$($_.Name)/um/x64/msi.lib")
    } | Select-Object -First 1 -ExpandProperty Name
if (!$sdk -or !$tools) { throw 'Windows 10 SDK and MSVC x64 are required for the MSI interface.' }
$assets = Join-Path (Split-Path $PSScriptRoot) 'src/Kazumi/Assets'
$ui = Join-Path $PSScriptRoot 'ui'
$common = @('/nologo','/O2','/MT','/LD','/EHsc','/utf-8','/W4','/WX','/std:c++17','/permissive-','/guard:cf','/sdl',
    '/DUNICODE','/D_UNICODE','/D_WIN32_WINNT=0x0A00','/D_WIN32_MSI=500','/DNOMINMAX',"/I$tools/include",
    "/I$kits/Include/$sdk/ucrt", "/I$kits/Include/$sdk/shared", "/I$kits/Include/$sdk/um")
$link = @('/link','/nologo','/incremental:no','/guard:cf','/CETCOMPAT','/DYNAMICBASE','/NXCOMPAT','/HIGHENTROPYVA',
    "/LIBPATH:$tools/lib/x64", "/LIBPATH:$kits/Lib/$sdk/ucrt/x64", "/LIBPATH:$kits/Lib/$sdk/um/x64",
    'kernel32.lib','msi.lib','advapi32.lib','shell32.lib','ole32.lib','user32.lib','uuid.lib')
Push-Location -LiteralPath $OutputDirectory
try {
    & "$kits/bin/$sdk/x64/rc.exe" /nologo /i "$assets" /fo identity.res "$ui/Identity.rc"
    if ($LASTEXITCODE) { throw 'Could not embed Kazumi artwork.' }
    & "$tools/bin/Hostx64/x64/cl.exe" @common /Fe:KazumiWizard.dll "$ui/Wizard.cpp" "$ui/Destination.cpp" identity.res @link gdi32.lib gdiplus.lib shlwapi.lib dwmapi.lib comctl32.lib
    if ($LASTEXITCODE) { throw 'Installer UI compilation failed.' }
    & "$tools/bin/Hostx64/x64/cl.exe" @common /Fe:KazumiDirectory.dll "$ui/Validate.cpp" Destination.obj @link
    if ($LASTEXITCODE) { throw 'Directory check compilation failed.' }
} finally {
    Pop-Location
}
