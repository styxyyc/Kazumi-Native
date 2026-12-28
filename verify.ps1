param(
    [switch]$Offline, [switch]$Online, [switch]$Recovery, [switch]$Package, [switch]$Background,
    [switch]$Installer, [switch]$Stress, [switch]$Resize, [switch]$Audio, [switch]$Direct, [switch]$OnlineRules,
    [switch]$WebPages, [switch]$RuleCatalog, [switch]$RequireSignature,
    [string]$SigningThumbprint,
    [string]$TimestampServer
)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if ($Installer -or $RequireSignature -or $SigningThumbprint -or $TimestampServer) { $Package = $true }
    if ($RequireSignature -and !$SigningThumbprint) { throw 'Signed build requires a trusted signing thumbprint.' }
    [string[]]$restore = @()
    if ($Offline) { $restore = @('--no-restore') }
    dotnet build Kazumi.slnx -c Release --nologo @restore
    if ($LASTEXITCODE) { throw 'Release build failed' }
    dotnet run --project tests/Kazumi.Tests --no-build -c Release
    if ($LASTEXITCODE) { throw 'Core tests failed' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release
    if ($LASTEXITCODE) { throw 'Desktop verification failed' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --wheel
    if ($LASTEXITCODE) { throw 'Home wheel routing failed' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --settings
    if ($LASTEXITCODE) { throw 'Inline settings navigation failed' }
    $extra = @('--icons','--web','--selection','--quick-rules')
    if ($Audio) { $extra += '--audio' }
    if ($Resize) { $extra += '--resize' }
    if ($Direct) { $extra += '--direct','--direct-home' }
    if ($OnlineRules) { $extra += '--rules-online' }
    foreach ($scenario in $extra) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- $scenario
        if ($LASTEXITCODE) { throw "Desktop verification failed for $scenario" }
    }
    # Network diagnostics are opt-in. These inspect public manifests and response
    # headers only, without downloading playback segments or using a personal account.
    if ($WebPages) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --web-pages
        if ($LASTEXITCODE) { throw 'Episode 1/2 public metadata check failed' }
    }
    if ($RuleCatalog) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --web-pages --catalog
        if ($LASTEXITCODE) { throw 'Could not run public rule diagnostics' }
    }
    if ($Stress) {
        dotnet run --project tests/Kazumi.Tests --no-build -c Release -- --stress
        if ($LASTEXITCODE) { throw 'Media library stress test failed' }
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --stress
        if ($LASTEXITCODE) { throw 'Large WPF library playback test failed' }
    }
    if ($Background) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --background
        if ($LASTEXITCODE) { throw 'Windows BITS handoff verification failed' }
    }
    if ($Recovery) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --recovery
        if ($LASTEXITCODE) { throw 'HLS stall recovery verification failed' }
    }
    if ($Online) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --online
        if ($LASTEXITCODE) { throw 'Online catalogue verification failed' }
    }
    if ($Package) {
        $sign = @{ RequireSignature = $RequireSignature; SigningThumbprint = $SigningThumbprint; TimestampServer = $TimestampServer }
        & "$PSScriptRoot/publish.ps1" -NoRestore:$Offline @sign
        $version = ([xml](Get-Content -Raw 'Directory.Build.props')).Project.PropertyGroup.Version
        $name = "Kazumi-$version-win-x64"
        $directory = (Resolve-Path -LiteralPath "out/$name").Path
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --installer $directory
        if ($LASTEXITCODE) { throw 'Product identity and installer validation failed' }
        if ($Installer) {
            & ./installer/Test-Msi.ps1 -Source $directory -Version $version -Layout
            & ./installer/Test-Lifecycle.ps1 -Source $directory
            & ./installer/Test-WizardPayload.ps1 -Source $directory
        }
        $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath "out/$name.zip").Path)
        try {
            $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($file in $zip.Entries) {
                if (!$file.Name) { continue }
                $relative = $file.FullName.Replace('\','/')
                if (!$relative.StartsWith("$name/") -or $relative.Contains('..') -or !$visited.Add($relative)) { throw "Invalid ZIP entry $relative" }
                $path = Join-Path $PSScriptRoot "out/$relative"
                $stream = $file.Open()
                try {
                    $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))
                    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $actual) { throw "Hash mismatch $relative" }
                } finally { $stream.Dispose() }
            }
            if ($visited.Count -ne @(Get-ChildItem -LiteralPath $directory -File -Recurse).Count) { throw 'Files missing from archive' }
            Write-Output "Verified $($visited.Count) ZIP entries with SHA-256."
        } finally { $zip.Dispose() }
        $previous = Get-ChildItem -LiteralPath 'out' -Directory |
            Where-Object { $_.Name -match '^Kazumi-\d+\.\d+\.\d+-win-x64$' -and $_.Name -ne $name } |
            Where-Object { [version]($_.Name.Split('-')[1]) -lt [version]$version } |
            Sort-Object { [version]($_.Name.Split('-')[1]) } -Descending | Select-Object -First 1
        $options = @('--verify-package', "out/$name.zip")
        if ($previous) { $options += $previous.FullName }
        dotnet run --project tests/Kazumi.Tests --no-build -c Release -- @options
        if ($LASTEXITCODE) { throw 'Package extraction verification failed' }
        # Always compare at a resume point in a freshly extracted, self-contained runtime.
        # Starting a player first can conceal a cold LibVLC plug-in initialization timeout.
        $root = (Resolve-Path -LiteralPath '.builds').Path
        $suffix = 'portable-smoke-' + [guid]::NewGuid().ToString('N')
        $temporary = Join-Path $root $suffix
        if (Test-Path -LiteralPath $temporary) { throw 'Test extraction directory is occupied' }
        $bin = (Resolve-Path -LiteralPath 'tests/Kazumi.Smoke/bin/Release/net10.0-windows10.0.19041.0/win-x64').Path
        try {
            [IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath "out/$name.zip").Path, $temporary)
            $bundle = Join-Path $temporary $name
            foreach ($ext in 'exe','dll') {
                Copy-Item -LiteralPath (Join-Path $bin "Kazumi.Smoke.$ext") -Destination $bundle
            }
            foreach ($ext in 'runtimeconfig.json','deps.json') {
                Copy-Item -LiteralPath (Join-Path $bundle "Kazumi.$ext") -Destination (Join-Path $bundle "Kazumi.Smoke.$ext")
            }
            & (Join-Path $bundle 'Kazumi.Smoke.exe') --probes
            if ($LASTEXITCODE) { throw 'Cold-start resume samples failed in portable runtime' }
            $portableScenarios = @('--web', '--selection')
            if ($Audio) { $portableScenarios += '--audio' }
            foreach ($scenario in $portableScenarios) {
                Write-Host "Portable runtime check $scenario"
                & (Join-Path $bundle 'Kazumi.Smoke.exe') $scenario
                if ($LASTEXITCODE) { throw "Portable playback verification failed for $scenario" }
            }
        } finally {
            if (Test-Path -LiteralPath $temporary) {
                $actual = (Resolve-Path -LiteralPath $temporary).Path
                if ($actual -ne $temporary -or [IO.Path]::GetDirectoryName($actual) -ne $root -or
                    [IO.Path]::GetFileName($actual) -ne $suffix -or (Get-Item -LiteralPath $actual).LinkType) {
                    throw 'Unexpected smoke extraction path'
                }
                Remove-Item -LiteralPath $actual -Recurse -Force
            }
        }
    }
} finally { Pop-Location }
