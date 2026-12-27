using System.Buffers.Binary;
using System.Runtime.CompilerServices;

namespace Kazumi.Core;

/// <summary>Conservative eligibility for decoded, rectangular H.264 MP4 frames. No network probing or secondary decoder.</summary>
public sealed record ScalePlan(int Width, int Height, double FramesPerSecond)
{
    public int Pitch => (Width * 4 + 31) & ~31;
    public int Lines => (Height + 31) & ~31;
    public int OutputWidth => Width * 2;
    public int OutputHeight => Height * 2;

    public bool Supported => Width is >= 32 and <= 1280 && Height is >= 32 and <= 1280 &&
        Width * Height <= 1280 * 720 && FramesPerSecond is > 0 and <= 30.1;

    public bool AllowsFile(string path)
    {
        if (!Supported || !Path.IsPathFullyQualified(path) || path.StartsWith(@"\\", StringComparison.Ordinal) ||
            Path.GetExtension(path).ToLowerInvariant() is not (".mp4" or ".m4v" or ".mov")) return false;
        try
        {
            using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            Span<byte> atom = stackalloc byte[16];
            for (int i = 0; i < 128 && input.Position + 8 <= input.Length; i++)
            {
                long start = input.Position;
                input.ReadExactly(atom[..8]);
                long length = BinaryPrimitives.ReadUInt32BigEndian(atom);
                if (length == 1)
                {
                    input.ReadExactly(atom[8..]);
                    length = BinaryPrimitives.ReadInt64BigEndian(atom[8..]);
                }
                if (length < input.Position - start || length > input.Length - start) return false;
                if (atom[4..8].SequenceEqual("moov"u8))
                {
                    if (length > 16 * 1024 * 1024) return false;
                    byte[] payload = new byte[start + length - input.Position];
                    input.ReadExactly(payload);
                    return CompatibleMovie(payload);
                }
                input.Position = start + length;
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or NotSupportedException) { }
        return false;
    }

    internal static bool CompatibleMovie(ReadOnlySpan<byte> movie)
    {
        // A missing colour box is common in 8-bit SDR MP4. Decline protected tracks, HDR and
        // unusual colour profiles instead of discarding that metadata during conversion to RV32.
        if (movie.IndexOf("encv"u8) >= 0 || movie.IndexOf("sinf"u8) >= 0 || movie.IndexOf("clap"u8) >= 0 ||
            movie.IndexOf("dvcC"u8) >= 0 || movie.IndexOf("mdcv"u8) >= 0 || movie.IndexOf("clli"u8) >= 0) return false;
        int codec = movie.IndexOf("avcC"u8);
        if (codec < 0 || movie.Length < codec + 8 || movie[codec+4] != 1 || movie[codec+5] is not (66 or 77 or 88 or 100)) return false;
        int color = movie.IndexOf("colr"u8);
        if (color < 0) return true;
        var box = movie[(color+4)..];
        return box.Length >= 10 && (box[..4].SequenceEqual("nclc"u8) || box[..4].SequenceEqual("nclx"u8)) &&
            BinaryPrimitives.ReadUInt16BigEndian(box[4..]) is 1 or 2 or 5 or 6 &&
            BinaryPrimitives.ReadUInt16BigEndian(box[6..]) is 1 or 2 or 6 or 13;
    }
}

/// <summary>Two-pass, edge-directed 2x interpolation in BGR32. The original samples remain on the even lattice.</summary>
public static class SpatialUpscaler
{
    private static readonly ParallelOptions Parallelism = new() { MaxDegreeOfParallelism = Math.Clamp(Environment.ProcessorCount / 2, 1, 6) };

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static int Average(int a, int b) => (a & b) + (((a ^ b) & 0x00fefefe) >> 1);

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static int Luma(int pixel) => ((pixel >> 16) & 255) + 2 * ((pixel >> 8) & 255) + (pixel & 255);

    [MethodImpl(MethodImplOptions.AggressiveInlining)]
    private static int AlongEdge(int a, int b, int c, int d)
    {
        int gradient = Math.Abs(Luma(a) - Luma(b)) - Math.Abs(Luma(c) - Luma(d));
        int ab = Average(a, b), cd = Average(c, d);
        // Favour the direction which crosses the least contrast. Blend near ties to avoid flicker.
        if (gradient > 96) return cd;
        if (gradient < -96) return ab;
        int center = Average(ab, cd);
        return gradient > 24 ? Average(cd, center) : gradient < -24 ? Average(ab, center) : center;
    }

    public static void Render(ScalePlan plan, int[] source, int[] output)
    {
        if (!plan.Supported || source.Length < plan.Pitch / 4 * plan.Height ||
            output.Length < plan.OutputWidth * plan.OutputHeight || ReferenceEquals(source, output))
            throw new ArgumentException("视频帧尺寸或缓存区不匹配。");
        int w = plan.Width, h = plan.Height, pitch = plan.Pitch / 4, stride = w * 2;
        Parallel.For(0, h, Parallelism, y =>
        {
            int row = y * pitch, below = y + 1 < h ? row + pitch : row, dest = 2 * y * stride;
            for (int x = 0; x < w - 1; x++, dest += 2)
            {
                int a = source[row + x], b = source[row + x + 1], c = source[below + x], d = source[below + x + 1];
                output[dest] = a;
                output[dest + stride + 1] = AlongEdge(a, d, b, c);
            }
            output[dest] = source[row + w - 1];
            output[dest + stride + 1] = Average(source[row + w - 1], source[below + w - 1]);
        });
        // Both neighbours on the orthogonal axis are now present for each remaining half-pixel.
        Parallel.For(0, h, Parallelism, y =>
        {
            int at = 2 * y * stride, below = y + 1 < h ? 2 * stride : 0;
            for (int x = 0; x < w; x++, at += 2)
            {
                int left = output[at];
                int right = x == w - 1 ? left : output[at + 2];
                int down = output[at + below];
                int center = output[at + stride + 1];
                output[at + 1] = y == 0 || x == w-1 ? Average(left, right)
                    : AlongEdge(left, right, output[at - stride + 1], center);
                output[at + stride] = x == 0 || y == h-1 ? Average(left, down)
                    : AlongEdge(left, down, output[at + stride - 1], center);
            }
        });
    }
}
