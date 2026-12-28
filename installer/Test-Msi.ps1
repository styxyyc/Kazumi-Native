param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][version]$Version,[switch]$Layout)
$ErrorActionPreference = 'Stop'
$directory = (Resolve-Path -LiteralPath $Source).Path
$msi = (Resolve-Path -LiteralPath "$directory.msi").Path
$inventory = @(Get-Content -LiteralPath (Join-Path $directory 'Kazumi.portable') |
    Select-Object -Skip 1)
function Read-KazumiColumn([string]$Query) {
    $view = $database.OpenView($Query)
    try {
        [void]$view.Execute()
        while ($record = $view.Fetch()) {
            try { $record.StringData(1) }
            finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($record) }
        }
    } finally {
        [void]$view.Close()
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view)
    }
}
function Test-KazumiInstallerTables {
    $engine = New-Object -ComObject WindowsInstaller.Installer
    $database = $engine.OpenDatabase($msi,0)
    try {
        $tables = Read-KazumiColumn 'SELECT `Name` FROM `_Tables`'
        if ($tables -contains 'ServiceInstall' -or $tables -notcontains 'MsiEmbeddedUI' -or
            (Read-KazumiColumn 'SELECT `FileName` FROM `MsiEmbeddedUI`') -ne 'KazumiWizard.dll') {
            throw 'Expected the native Kazumi installer interface without any services.'
        }
        $checks = @(Read-KazumiColumn 'SELECT `Action` FROM `CustomAction`')
        if ($checks.Count -ne 1 -or $checks[0] -ne 'CheckDestination' -or
            (Read-KazumiColumn 'SELECT `Type` FROM `CustomAction`') -ne 1 -or
            (Read-KazumiColumn 'SELECT `Source` FROM `CustomAction`') -ne 'DirectoryCheck' -or
            (Read-KazumiColumn 'SELECT `Target` FROM `CustomAction`') -ne 'CheckDestination') {
            throw 'Only the immediate destination check is expected.'
        }
        if ((Read-KazumiColumn "SELECT Value FROM Property WHERE Property='ProductVersion'") -ne $Version.ToString(3) -or
            (Read-KazumiColumn "SELECT Value FROM Property WHERE Property='UpgradeCode'") -ne '{8213CBBD-EA76-4579-B377-FDFC77A8323F}' -or
            (Read-KazumiColumn "SELECT Value FROM Property WHERE Property='ALLUSERS'") -or
            (Read-KazumiColumn "SELECT Value FROM Property WHERE Property='KazumiTestRoot'") -or
            (Read-KazumiColumn "SELECT Value FROM Property WHERE Property='INSTALLFOLDER'") -or
            (Read-KazumiColumn "SELECT Value FROM Property WHERE Property='SHORTCUTDIR'") -or
            (Read-KazumiColumn 'SELECT `Cabinet` FROM `Media`') -notlike '#*' -or
            (Read-KazumiColumn 'SELECT `Target` FROM `Shortcut`') -ne '[#Application]') { throw 'Invalid product, context or path.' }
        $files = @(Read-KazumiColumn 'SELECT `FileName` FROM `File`')
        if ($files.Count -ne $inventory.Count -or ($files | Where-Object { $_ -match '(Kazumi\.portable|Kazumi-Setup\.msi)$' })) {
            throw 'Unexpected Windows Installer payload.'
        }
        $actions = @(Read-KazumiColumn 'SELECT `Action` FROM `InstallExecuteSequence` ORDER BY `Sequence`')
        if ($actions.IndexOf('CheckDestination') -lt 0 -or $actions.IndexOf('CheckDestination') -ge $actions.IndexOf('CostInitialize')) {
            throw 'Directory validation must run before path resolution and file changes.'
        }
        if ($actions.IndexOf('InstallExecute') -lt 0 -or $actions.IndexOf('RemoveExistingProducts') -le $actions.IndexOf('InstallExecute') -or
            $actions.IndexOf('RemoveExistingProducts') -ge $actions.IndexOf('InstallFinalize')) { throw 'Unsafe major upgrade order.' }
        Write-Output "Verified Windows Installer metadata, per-user scope, transaction and $($files.Count) files."
    } finally {
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($database)
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($engine)
    }
}
Test-KazumiInstallerTables
if (!$Layout) { return }
# Administrative extraction uses MSI's real source resolution without registering an application.
$base = (Resolve-Path -LiteralPath (Join-Path (Split-Path $PSScriptRoot) '.builds')).Path
$token = 'layout-' + [Guid]::NewGuid().ToString('N')
$layoutPath = Join-Path $base $token
if (Test-Path -LiteralPath $layoutPath) { throw 'Layout test path occupied.' }
$arguments = '/a "{0}" /qn /norestart TARGETDIR="{1}" /L*v "{1}.log"' -f $msi,$layoutPath
$process = Start-Process -FilePath (Join-Path ([Environment]::SystemDirectory) 'msiexec.exe') -WindowStyle Hidden -Wait -PassThru -ArgumentList $arguments
if ($process.ExitCode) { throw "Administrative MSI image failed. Inspect $layoutPath.log" }
$apps = @(Get-ChildItem -LiteralPath $layoutPath -File -Recurse -Filter 'Kazumi.exe')
if ($apps.Count -ne 1) { throw 'Expected one application in administrative image.' }
$image = $apps[0].Directory.FullName
if (@(Get-ChildItem -LiteralPath $layoutPath -Recurse -File).Count -ne $inventory.Count + 1) { throw 'Unexpected layout files.' }
foreach ($entry in $inventory) {
    if ((Get-FileHash -LiteralPath (Join-Path $directory $entry)).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $image $entry)).Hash) { throw "Layout mismatch: $entry" }
}
Write-Output "MSI administrative extraction: verified $($inventory.Count) application files against portable build."
$resolved = (Resolve-Path -LiteralPath $layoutPath).Path
if ($resolved -ne $layoutPath -or [IO.Path]::GetDirectoryName($resolved) -ne $base -or
    [IO.Path]::GetFileName($resolved) -ne $token -or (Get-Item -LiteralPath $resolved).LinkType) {
    throw 'Unexpected administrative image path.'
}
Remove-Item -LiteralPath $resolved -Recurse -Force
