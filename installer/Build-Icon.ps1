# Windows ICO packaging using the project's existing native brand layers.
# Run with PowerShell 7 on Windows, in STA mode.
param([switch]$Check)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore,WindowsBase,PresentationFramework
$assets = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Kazumi/Assets'
$brand = Join-Path $PSScriptRoot 'Brand'
function Read-KazumiIconLayer([string]$Path, [int]$Expected) {
    $layer = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$Path,
        [Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat,
        [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    if ($layer.PixelWidth -ne $Expected -or $layer.PixelHeight -ne $Expected) {
        throw "Check the source coordinate system for $Path"
    }
    return $layer
}

# Foot.svg is the full silhouette beneath Lens and Crown. Use it as a WPF clip
# for the original rendered face, including its gradients and soft fold shading.
$art = Read-KazumiIconLayer (Join-Path $assets 'AppIcon.png') 294
$light = Read-KazumiIconLayer (Join-Path $brand 'Light.png') 1024
$svg = [xml](Get-Content -LiteralPath (Join-Path $brand 'Foot.svg') -Raw)
$foot = [Windows.Media.Geometry]::Parse($svg.svg.path.d)
$visual = [Windows.Media.DrawingVisual]::new()
$dc = $visual.RenderOpen()
try {
    # Original Kazumi.icon Light layer, daylight sRGB tint and unmodified alpha.
    $dc.PushOpacityMask([Windows.Media.ImageBrush]::new($light))
    $ink = [Windows.Media.SolidColorBrush]::new([Windows.Media.Color]::FromRgb(163,109,72))
    $dc.DrawRectangle($ink, $null, [Windows.Rect]::new(0,0,1024,1024))
    $dc.Pop()
    # The exported 256px tile begins at (19,16) on a 294px canvas.
    $dc.PushClip($foot)
    $dc.DrawImage($art, [Windows.Rect]::new(-19*4,-16*4,294*4,294*4))
    $dc.Pop()
} finally { $dc.Close() }
$source = [Windows.Media.Imaging.RenderTargetBitmap]::new(1024,1024,96,96,[Windows.Media.PixelFormats]::Pbgra32)
$source.Render($visual)
# Use one uniform viewport for the entire mark. Never size the K independently.
$mark = [Windows.Media.Imaging.CroppedBitmap]::new($source,[Windows.Int32Rect]::new(80,80,864,864))

$streams = [Collections.Generic.List[IO.MemoryStream]]::new()
$container = [IO.MemoryStream]::new()
$writer = [IO.BinaryWriter]::new($container)
try {
    $sizes = @(16,20,24,28,30,32,36,40,44,48,56,60,64,72,80,96,128,256)
    foreach ($size in $sizes) {
        $ratio = $size / $mark.PixelWidth
        $frame = [Windows.Media.Imaging.TransformedBitmap]::new($mark,[Windows.Media.ScaleTransform]::new($ratio,$ratio))
        if ($frame.PixelWidth -ne $size -or $frame.PixelHeight -ne $size) { throw "Wrong icon frame $size" }
        $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($frame))
        $stream = [IO.MemoryStream]::new()
        $streams.Add($stream)
        $encoder.Save($stream)
    }
    $writer.Write([uint16]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]$streams.Count)
    $offset = 6 + 16 * $streams.Count
    $index = 0
    foreach ($stream in $streams) {
        $width = [byte]($sizes[$index++] % 256) # ICO records a 256px frame as zero.
        $writer.Write($width)
        $writer.Write($width)
        $writer.Write([uint16]0)
        $writer.Write([uint16]1)
        $writer.Write([uint16]32)
        $writer.Write([uint32]$stream.Length)
        $writer.Write([uint32]$offset)
        $offset += $stream.Length
    }
    foreach ($stream in $streams) { $stream.WriteTo($container) }
    $writer.Flush()
    # The installer and the offline README both use the 256px ICO frame.
    $png = $streams[$sizes.IndexOf(256)].ToArray()
    $outputs = @{
        (Join-Path $assets 'Kazumi.ico') = $container.ToArray()
        (Join-Path $assets 'WindowsMark.png') = $png
        (Join-Path (Split-Path -Parent $PSScriptRoot) 'docs/screenshots/icon.png') = $png
    }
    foreach ($path in $outputs.Keys) {
        if ($Check) {
            if (![Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($path),$outputs[$path])) {
                throw "$path differs from the Windows icon build."
            }
        } else {
            [IO.File]::WriteAllBytes($path,$outputs[$path])
        }
    }
    Write-Output "Windows icon group verified: $($streams.Count) sizes, $($container.Length) bytes."
} finally {
    foreach ($stream in $streams) { $stream.Dispose() }
    $writer.Dispose()
    $container.Dispose()
}
