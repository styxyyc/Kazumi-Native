param([switch]$Offline, [switch]$Online, [switch]$Recovery, [switch]$Package)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    [string[]]$restore = @()
    if ($Offline) { $restore = @('--no-restore') }
    dotnet build Kazumi.slnx -c Release --nologo @restore
    if ($LASTEXITCODE) { throw 'Release build failed' }
    dotnet run --project tests/Kazumi.Tests --no-build -c Release
    if ($LASTEXITCODE) { throw 'Core tests failed' }
    dotnet run --project tests/Kazumi.Smoke --no-build -c Release
    if ($LASTEXITCODE) { throw 'Desktop verification failed' }
    if ($Recovery) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --recovery
        if ($LASTEXITCODE) { throw 'HLS stall recovery verification failed' }
    }
    if ($Online) {
        dotnet run --project tests/Kazumi.Smoke --no-build -c Release -- --online
        if ($LASTEXITCODE) { throw 'Online catalogue verification failed' }
    }
    if ($Package) {
        & "$PSScriptRoot/publish.ps1" -NoRestore:$Offline
        $version = ([xml](Get-Content -Raw 'Directory.Build.props')).Project.PropertyGroup.Version
        $name = "Kazumi-$version-win-x64"
        $directory = (Resolve-Path -LiteralPath "out/$name").Path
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
    }
} finally { Pop-Location }
