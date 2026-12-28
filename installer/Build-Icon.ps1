# Compile the existing app mark into a Windows icon group. The PNG stays untouched
# and retains its outer gutter for the installation wizard. Run with PowerShell 7.
param([switch]$Check)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$assets = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Kazumi/Assets'
$source = [Drawing.Bitmap]::new((Join-Path $assets 'AppIcon.png'))
$streams = [Collections.Generic.List[IO.MemoryStream]]::new()
$container = [IO.MemoryStream]::new()
$writer = [IO.BinaryWriter]::new($container)
try {
    # Bounds of the original 256px tile within its 294px canvas, including the
    # rounded corners. Do not shrink the tile again to allow for a second shadow.
    if ($source.Width -ne 294 -or $source.Height -ne 294) { throw 'Check the new icon tile bounds.' }
    $tile = [Drawing.Rectangle]::new(19,16,256,256)
    $sizes = @(16,20,24,28,30,32,36,40,44,48,56,60,64,72,80,96,128,256)
    foreach ($size in $sizes) {
        $target = [Drawing.Bitmap]::new($size,$size,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $graphics = [Drawing.Graphics]::FromImage($target)
        try {
            $graphics.CompositingMode = [Drawing.Drawing2D.CompositingMode]::SourceCopy
            $graphics.InterpolationMode = [Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $graphics.PixelOffsetMode = [Drawing.Drawing2D.PixelOffsetMode]::Half
            $graphics.DrawImage($source,[Drawing.Rectangle]::new(0,0,$size,$size),$tile,[Drawing.GraphicsUnit]::Pixel)
            $stream = [IO.MemoryStream]::new()
            $streams.Add($stream)
            $target.Save($stream,[Drawing.Imaging.ImageFormat]::Png)
        } finally {
            $graphics.Dispose()
            $target.Dispose()
        }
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
    $path = Join-Path $assets 'Kazumi.ico'
    if ($Check) {
        if (![Linq.Enumerable]::SequenceEqual([IO.File]::ReadAllBytes($path),$container.ToArray())) {
            throw 'Kazumi.ico differs from the current icon build.'
        }
    } else {
        [IO.File]::WriteAllBytes($path,$container.ToArray())
    }
    Write-Output "Windows icon group verified: $($streams.Count) sizes, $($container.Length) bytes."
} finally {
    $source.Dispose()
    foreach ($stream in $streams) { $stream.Dispose() }
    $writer.Dispose()
    $container.Dispose()
}
