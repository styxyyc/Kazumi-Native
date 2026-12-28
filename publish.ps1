param(
    [switch]$SkipArchive, [switch]$NoRestore,
    [switch]$RequireSignature,
    [string]$SigningThumbprint,
    [string]$TimestampServer
)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $version = ([xml](Get-Content -Raw 'Directory.Build.props')).Project.PropertyGroup.Version
    $name = "Kazumi-$version-win-x64"
    if ($RequireSignature -and !$SigningThumbprint) { throw 'Signed build requires a trusted signing thumbprint.' }
    if ([bool]$SigningThumbprint -ne [bool]$TimestampServer) { throw 'Pass both -SigningThumbprint and -TimestampServer.' }
    $outputRoot = [IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot 'out')).FullName
    if ((Get-Item -LiteralPath $outputRoot).LinkType) { throw 'Unexpected output directory link.' }
    $destination = Join-Path $outputRoot $name
    $work = Join-Path $PSScriptRoot ('.builds/publish-' + [guid]::NewGuid().ToString('N'))
    $out = Join-Path $work $name
    [void][IO.Directory]::CreateDirectory($out)
    if (!(Test-Path -LiteralPath "docs/releases/windows-v$version.md") -or
        !(Select-String -LiteralPath 'README.md' -SimpleMatch "$name.zip" -Quiet) -or
        !(Select-String -LiteralPath 'CHANGELOG.md' -SimpleMatch "## $version " -Quiet)) {
        throw 'Update Windows release notes, README and CHANGELOG before packaging.'
    }
    [string[]]$restore = @()
    if ($NoRestore) { $restore = @('--no-restore') }
    dotnet publish src/Kazumi/Kazumi.csproj @restore -c Release -r win-x64 --self-contained true -o $out -p:DebugType=None -p:DebugSymbols=false -p:SatelliteResourceLanguages=zh-Hans
    if ($LASTEXITCODE -ne 0) { throw 'Publish failed' }
    foreach ($required in 'Kazumi.exe','Assets/Dusk.mp4','libvlc/win-x64/libvlc.dll','coreclr.dll','PresentationFramework.dll','WinRT.Runtime.dll','Microsoft.Windows.SDK.NET.dll','tesseract55.dll','leptonica-1.87.0.dll','tessdata/chi_sim.traineddata','tessdata/jpn.traineddata','tessdata/eng.traineddata','LICENSE','NOTICE.md','LGPL-2.1.txt') {
        if (!(Test-Path -LiteralPath (Join-Path $out $required))) { throw "Missing $required" }
    }
    Copy-Item -LiteralPath 'README.md','CHANGELOG.md' -Destination $out
    Copy-Item -LiteralPath 'docs' -Destination $out -Recurse -Force
    $packages = (dotnet nuget locals global-packages --list) -replace '^.*?: ', ''
    $sdk = ([xml](Get-Content -Raw "src/Kazumi/Kazumi.csproj")).Project.ItemGroup.PackageReference | Where-Object Include -eq 'Microsoft.Web.WebView2'
    foreach ($file in 'LICENSE.txt','NOTICE.txt') {
        Copy-Item -LiteralPath (Join-Path $packages "microsoft.web.webview2/$($sdk.Version)/$file") -Destination "$out/WebView2-$file"
    }
    if (Test-Path -LiteralPath "$out/tesseract.exe") { throw 'Unexpected OCR command-line executable' }
    $ocr = ([xml](Get-Content -Raw "src/Kazumi/Kazumi.csproj")).Project.ItemGroup.PackageReference | Where-Object Include -eq 'TesseractOCR'
    foreach ($file in 'leptonica.txt','tesseract.txt') {
        Copy-Item -LiteralPath (Join-Path $packages "tesseractocr/$($ocr.Version)/native-licenses/$file") -Destination "$out/OCR-$file"
    }
    $assets = Get-Content -Raw "src/Kazumi/obj/project.assets.json" | ConvertFrom-Json -AsHashtable
    foreach ($key in $assets.libraries.Keys | Where-Object { $_ -like 'Microsoft.Extensions.*/*' }) {
        $dependencyName = $key.Split('/')[0]
        $notice = Join-Path $packages "$key/THIRD-PARTY-NOTICES.TXT"
        if ((Test-Path -LiteralPath "$out/$dependencyName.dll") -and (Test-Path -LiteralPath $notice)) {
            Copy-Item -LiteralPath $notice -Destination "$out/$dependencyName-NOTICES.txt"
        }
    }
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
    $sign = @{ Source = $out; Thumbprint = $SigningThumbprint; TimestampServer = $TimestampServer }
    if ($SigningThumbprint) { & ./installer/Authenticode.ps1 @sign -Action Application }
    & ./installer/Build-Msi.ps1 -Source $out -Version $version -NoRestore:$NoRestore -SigningThumbprint $SigningThumbprint -TimestampServer $TimestampServer
    if ($SigningThumbprint) {
        & ./installer/Authenticode.ps1 @sign -Action Installer
        & ./installer/Authenticode.ps1 @sign -Action Verify
    } else { Write-Output 'Unsigned Windows preview. No signing key requested.' }
    $inventory = @("Kazumi Native Windows $version")
    $inventory += Get-ChildItem -LiteralPath $out -File -Recurse |
        ForEach-Object { [IO.Path]::GetRelativePath($out,$_.FullName).Replace('\','/') } |
        Where-Object { $_ -ne 'Kazumi.portable' } | Sort-Object
    $inventory | Set-Content -LiteralPath "$out/Kazumi.portable" -Encoding utf8NoBOM
    # COM may keep a view open until PowerShell reclaims its wrappers. Terminate
    # the read-only inspector before moving any output, especially the .msi.
    & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -NonInteractive -File "$PSScriptRoot/installer/Test-Msi.ps1" -Source $out -Version $version
    if ($LASTEXITCODE) { throw 'Installer database validation failed.' }
    $setupDigest = (Get-FileHash -LiteralPath "$out.msi" -Algorithm SHA256).Hash
    "$setupDigest  $name.msi" | Set-Content -LiteralPath "$out.msi.sha256" -Encoding ASCII
    if (!$SkipArchive) {
        Compress-Archive -LiteralPath $out -DestinationPath "$out.zip" -CompressionLevel Optimal
        $digest = (Get-FileHash -LiteralPath "$out.zip" -Algorithm SHA256).Hash
        "$digest  $name.zip" | Set-Content -LiteralPath "$out.zip.sha256" -Encoding ASCII
    }
    # Always package a new directory. No files from an earlier run can leak into the MSI or ZIP.
    if (Test-Path -LiteralPath $destination) {
        $existing = Get-Item -LiteralPath $destination
        if (!$existing.PSIsContainer -or $existing.LinkType -or $existing.Parent.FullName -ne $outputRoot -or
            $existing.Name -ne $name -or !(Test-Path -LiteralPath "$destination/Kazumi.portable")) {
            throw 'Unrecognized publish destination. Choose a clean output folder.'
        }
        [IO.Directory]::Move($destination,(Join-Path $work 'previous'))
        Write-Output "Previous local build preserved at $work/previous"
    }
    [IO.Directory]::Move($out,$destination)
    [IO.File]::Move("$out.msi","$destination.msi",$true)
    [IO.File]::Move("$out.msi.sha256","$destination.msi.sha256",$true)
    Write-Output "$name.msi  $setupDigest"
    if (!$SkipArchive) {
        [IO.File]::Move("$out.zip","$destination.zip",$true)
        [IO.File]::Move("$out.zip.sha256","$destination.zip.sha256",$true)
        Write-Output "$name.zip  $digest"
    }
} finally {
    Pop-Location
}
