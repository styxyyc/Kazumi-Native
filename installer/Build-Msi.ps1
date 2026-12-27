param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][version]$Version,
    [switch]$NoRestore,
    [string]$OutputFile,
    [Guid]$TestIdentity = [Guid]::Empty
)
$ErrorActionPreference = 'Stop'
$repository = Split-Path -Parent $PSScriptRoot
$package = (Resolve-Path -LiteralPath $Source).Path
if (!$OutputFile) { $OutputFile = "$package.msi" }
$OutputFile = [IO.Path]::GetFullPath($OutputFile)
if ([IO.Path]::GetExtension($OutputFile) -ne '.msi') { throw 'Expected .msi output.' }
$wix = Join-Path $repository '.builds/wix4/wix.exe'
if (!(Test-Path -LiteralPath $wix)) {
    if ($NoRestore) { throw 'WiX 4.0.6 is not available locally. First run publish.ps1 without -NoRestore.' }
    dotnet tool install wix --tool-path (Split-Path $wix) --version 4.0.6 --source https://api.nuget.org/v3/index.json
    if ($LASTEXITCODE) { throw 'Unable to restore WiX 4.0.6' }
}
$work = Join-Path $repository ('.builds/msi/' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$upgrade = [guid]'8213cbbd-ea76-4579-b377-fdfc77a8323f'
$name = 'Kazumi Native'
$testRoot = 'No'
$registry = 'Software\styxyyc\KazumiNative\Installer'
if ($TestIdentity -ne [Guid]::Empty) {
    $upgrade = $TestIdentity
    $testRoot = Join-Path $repository ('.builds/msi/test-' + $upgrade.ToString('N'))
    $name = 'Kazumi Test ' + $upgrade.ToString('N')
    $registry = 'Software\KazumiTest' + $upgrade.ToString('N')
}

# Install before removing the previous product. A stable component per file
# preserves reference counts for unchanged files, including during rollback.
function Get-KazumiInstallId([string]$Path) {
    $bytes = [Text.Encoding]::UTF8.GetBytes("$upgrade/" + $Path.ToLowerInvariant())
    $hash = [Security.Cryptography.SHA256]::HashData($bytes)
    return [guid]::new([byte[]]$hash[0..15])
}
function ConvertTo-KazumiXml([string]$Value) {
    return [Security.SecurityElement]::Escape($Value)
}

$tree = [Text.StringBuilder]::new()
$components = [Text.StringBuilder]::new()
[void]$tree.AppendLine('<Wix xmlns="http://wixtoolset.org/schemas/v4/wxs"><Fragment>')
[void]$components.AppendLine('<ComponentGroup Id="Payload">')
$directories = @{ '.' = 'INSTALLFOLDER' }
$count = 0
foreach ($folder in @((Get-Item -LiteralPath $package)) + @(Get-ChildItem -LiteralPath $package -Directory -Recurse | Sort-Object FullName)) {
    if ($folder.LinkType) { throw 'Links are not allowed in the package.' }
    $relative = [IO.Path]::GetRelativePath($package,$folder.FullName)
    $guid = Get-KazumiInstallId "file/$relative"
    $id = $guid.ToString('N')
    if ($relative -ne '.') {
        $parent = $directories[[IO.Path]::GetRelativePath($package,$folder.Parent.FullName)]
        $directories[$relative] = "D$id"
        [void]$tree.AppendLine(('<DirectoryRef Id="{0}"><Directory Id="D{1}" Name="{2}" /></DirectoryRef>' -f $parent,$id,(ConvertTo-KazumiXml $folder.Name)))
    }
    $files = @(Get-ChildItem -LiteralPath $folder.FullName -File | Where-Object {
        $relative -ne '.' -or $_.Name -ne 'Kazumi.portable'
    } | Sort-Object Name)
    if (!$files.Count) { continue }
    $first = $true
    foreach ($file in $files) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Reparse points are not allowed in the package.' }
        $path = [IO.Path]::GetRelativePath($package,$file.FullName)
        $component = Get-KazumiInstallId "path/$path"
        $key = $component.ToString('N')
        $fileId = if ($path -eq 'Kazumi.exe') { 'Application' } else { "F$key" }
        [void]$components.AppendLine(('<Component Id="C{0}" Guid="{1}" Directory="{2}">' -f $key,$component,$directories[$relative]))
        [void]$components.AppendLine(('<RegistryValue Root="HKCU" Key="{0}\Files" Name="{1}" Type="integer" Value="1" KeyPath="yes" />' -f $registry,$key))
        if ($first) {
            [void]$components.AppendLine(('<RemoveFolder Id="R{0}" On="uninstall" />' -f $id))
            $first = $false
        }
        [void]$components.AppendLine(('<File Id="{0}" Source="{1}" />' -f $fileId,(ConvertTo-KazumiXml $file.FullName)))
        [void]$components.AppendLine('</Component>')
        $count++
    }
}
[void]$tree.Append($components).AppendLine('</ComponentGroup></Fragment></Wix>')
$manifest = Join-Path $work 'Files.wxs'
$tree.ToString() | Set-Content -LiteralPath $manifest -Encoding utf8NoBOM
$target = Join-Path $work 'Kazumi-Setup.msi'
$icon = Join-Path $repository 'src/Kazumi/Assets/Kazumi.ico'
# Windows Installer's fixed 48px dialog control may upscale the first (16px)
# image in the multi-resolution .ico. Package the existing 48px frame on its own.
$dialogIcon = Join-Path $work 'Dialog.ico'
$bytes = [IO.File]::ReadAllBytes($icon)
foreach ($i in 0..([BitConverter]::ToUInt16($bytes,4)-1)) {
    $index = 6 + 16*$i
    if ($bytes[$index] -ne 48 -or $bytes[$index+1] -ne 48) { continue }
    $length = [BitConverter]::ToUInt32($bytes,$index+8)
    $offset = [BitConverter]::ToUInt32($bytes,$index+12)
    $frame = [byte[]]::new(22+$length)
    [Array]::Copy($bytes,$frame,4)
    $frame[4] = 1
    [Array]::Copy($bytes,$index,$frame,6,12)
    $frame[18] = 22
    [Array]::Copy($bytes,$offset,$frame,22,$length)
    [IO.File]::WriteAllBytes($dialogIcon,$frame)
    break
}
if (!(Test-Path -LiteralPath $dialogIcon)) { throw 'Missing 48px application icon.' }
$roll = $env:DOTNET_ROLL_FORWARD
try {
    $env:DOTNET_ROLL_FORWARD = 'Major'
    if ((& $wix --version) -notmatch '^4\.0\.6\+') { throw 'Unexpected WiX version.' }
    & $wix build "$PSScriptRoot/Kazumi.wxs" $manifest -arch x64 -intermediateFolder $work -o $target -pdbtype none -wx `
        -d "Version=$($Version.ToString(3))" -d "Name=$name" -d "UpgradeCode=$upgrade" -d "Registry=$registry" `
        -d "TestRoot=$testRoot" -d "ProductCode=$(Get-KazumiInstallId "product/$Version")" -d "Icon=$icon" -d "DialogIcon=$dialogIcon" -d "MenuGuid=$(Get-KazumiInstallId 'menu')"
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath $target)) { throw 'Windows Installer build failed.' }
} finally {
    $env:DOTNET_ROLL_FORWARD = $roll
}
Copy-Item -LiteralPath $target -Destination $OutputFile -Force
Write-Output "Windows Installer $Version, $count files in $($directories.Count) directories."
