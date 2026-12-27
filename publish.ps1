param([switch]$SkipArchive)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $name = 'Kazumi-0.1.0-win-x64'
    $out = Join-Path $PSScriptRoot "out/$name"
    dotnet publish src/Kazumi/Kazumi.csproj -c Release -r win-x64 --self-contained true -o $out -p:DebugType=embedded -p:DebugSymbols=false -p:SatelliteResourceLanguages=zh-Hans
    if ($LASTEXITCODE -ne 0) { throw 'Publish failed' }
    foreach ($required in 'Kazumi.exe','Assets/Dusk.mp4','libvlc/win-x64/libvlc.dll','coreclr.dll','PresentationFramework.dll','LICENSE','NOTICE.md','LGPL-2.1.txt') {
        if (!(Test-Path -LiteralPath (Join-Path $out $required))) { throw "Missing $required" }
    }
    Copy-Item -LiteralPath 'README.md' -Destination $out
    $packages = (dotnet nuget locals global-packages --list) -replace '^.*?: ', ''
    $frameworks = (Get-Content -Raw "$out/Kazumi.runtimeconfig.json" | ConvertFrom-Json).runtimeOptions.includedFrameworks
    foreach ($runtime in $frameworks) {
        $runtimeDir = Join-Path $packages "$($runtime.name).Runtime.win-x64/$($runtime.version)"
        foreach ($license in 'LICENSE','LICENSE.TXT','THIRD-PARTY-NOTICES.TXT') {
            $source = Join-Path $runtimeDir $license
            if (Test-Path -LiteralPath $source) {
                Copy-Item -LiteralPath $source -Destination "$out/$($runtime.name)-$license"
            }
        }
    }
    if (!$SkipArchive) {
        Compress-Archive -LiteralPath $out -DestinationPath "out/$name.zip" -CompressionLevel Optimal -Force
        Get-FileHash -LiteralPath "out/$name.zip" -Algorithm SHA256
    }
} finally {
    Pop-Location
}
