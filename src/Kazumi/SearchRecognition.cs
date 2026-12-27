using System.Windows.Media;
using System.Windows.Media.Imaging;
using TesseractOCR;
using TesseractOCR.Enums;

namespace Kazumi;

internal sealed record SearchPreview(byte[] Jpeg, BitmapImage Image);

internal static class SearchRecognition
{
    private static readonly SemaphoreSlim Queue = new(1);

    internal static SearchPreview Preview(string path, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var file = Path.GetFullPath(path);
        if (file.StartsWith(@"\\", StringComparison.Ordinal))
            throw new InvalidDataException("请选择本机图片。");
        using var input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (input.Length is 0 or > 16 * 1024 * 1024)
            throw new InvalidDataException("请选择不超过 16 MiB 的图片。");
        var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.IgnoreColorProfile |
            BitmapCreateOptions.DelayCreation, BitmapCacheOption.OnDemand);
        if (decoder is not (PngBitmapDecoder or JpegBitmapDecoder or BmpBitmapDecoder))
            throw new InvalidDataException("请选择 PNG、JPEG 或 BMP 截图。");
        var source = decoder.Frames[0];
        int width = source.PixelWidth, height = source.PixelHeight;
        if (width is <= 0 or > 16000 || height is <= 0 or > 16000 || (long)width * height > 24_000_000)
            throw new InvalidDataException("图片尺寸过大，请先裁剪到需要识别的画面。");
        input.Position = 0;
        var bitmap = Decode(input, width > height ? 1 : 2);
        var pixels = new FormatConvertedBitmap(bitmap, PixelFormats.Bgr24, null, 0);
        // Re-encode just the pixels: no path, original bytes, hidden frames or EXIF leave this method.
        foreach (int quality in new[] { 88, 76, 60 })
        {
            ct.ThrowIfCancellationRequested();
            var encoder = new JpegBitmapEncoder { QualityLevel = quality };
            encoder.Frames.Add(BitmapFrame.Create(pixels, null, null, null));
            using var output = new MemoryStream();
            encoder.Save(output);
            if (output.Length > 2 * 1024 * 1024) continue;
            output.Position = 0;
            return new(output.ToArray(), Decode(output, 0));
        }
        throw new InvalidDataException("预览图过大，请裁剪后重试。");

        BitmapImage Decode(Stream data, int scaleAxis)
        {
            var image = new BitmapImage();
            image.BeginInit();
            image.StreamSource = data;
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
            if (scaleAxis == 1 && width > 1600) image.DecodePixelWidth = 1600;
            if (scaleAxis == 2 && height > 1600) image.DecodePixelHeight = 1600;
            image.EndInit();
            image.Freeze();
            return image;
        }
    }

    internal static async Task<List<string>> ReadAsync(SearchPreview preview, CancellationToken ct)
    {
        await Queue.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            return await Task.Run(() =>
            {
                ct.ThrowIfCancellationRequested();
                string models = Path.Combine(AppContext.BaseDirectory, "tessdata");
                var matches = new List<(string Text, double Confidence, int Center, int Left, int Height)>();
                foreach (var language in new[] { "chi_sim", "jpn", "eng" })
                {
                    ct.ThrowIfCancellationRequested();
                    using var engine = new Engine(models, language, EngineMode.Default);
                    // A second pass at half scale helps with large title cards, but loses small captions.
                    if (ReadLines(engine, language, 1)) ReadLines(engine, language, .5);
                }

                var best = new List<(string Text, double Confidence, int Center, int Left, int Height)>();
                foreach (var candidate in matches.OrderByDescending(m => m.Confidence))
                {
                    if (best.Count >= 12) break;
                    if (best.Any(m => m.Text.Equals(candidate.Text, StringComparison.OrdinalIgnoreCase) ||
                        Math.Abs(m.Center - candidate.Center) < Math.Max(m.Height, candidate.Height) / 2 &&
                        Math.Abs(m.Left - candidate.Left) < Math.Max(m.Height, candidate.Height))) continue;
                    best.Add(candidate);
                }
                return best.Select(x => x.Text).ToList();

                bool ReadLines(Engine engine, string language, double scale)
                {
                    ct.ThrowIfCancellationRequested();
                    bool large = false;
                    using var image = GrayImage(preview.Image, scale);
                    using var page = engine.Process(image, PageSegMode.SparseText);
                    foreach (TesseractOCR.Layout.Block block in page.Layout)
                    foreach (TesseractOCR.Layout.Paragraph paragraph in block.Paragraphs)
                    foreach (TesseractOCR.Layout.TextLine line in paragraph.TextLines)
                    {
                        ct.ThrowIfCancellationRequested();
                        if (line.BoundingBox is not { } box) continue;
                        large |= box.Height >= 54;
                        var text = JoinCharacters(line.Text?.Trim() ?? "");
                        if (line.Confidence < 40 || text.Length is < 2 or > 180) continue;
                        bool recognized = language switch
                        {
                            "chi_sim" => text.Any(ch => ch is >= '\u3400' and <= '\u9fff'),
                            "jpn" => text.Any(ch => ch is >= '\u3040' and <= '\u30ff' or >= '\u3400' and <= '\u9fff'),
                            _ => text.Count(char.IsAsciiLetter) >= 2
                        };
                        if (recognized)
                            matches.Add((text, line.Confidence, (int)((box.Y1 + box.Height / 2) / scale),
                                (int)(box.X1 / scale), (int)(box.Height / scale)));
                    }
                    return large;
                }
            }, ct).ConfigureAwait(false);
        }
        finally { Queue.Release(); }
    }

    // Copy pixels into Leptonica directly. Its Windows stream decoder otherwise spools a temporary image.
    private static TesseractOCR.Pix.Image GrayImage(BitmapSource source, double scale)
    {
        if (scale != 1) source = new TransformedBitmap(source, new ScaleTransform(scale, scale));
        var gray = new FormatConvertedBitmap(source, PixelFormats.Gray8, null, 0);
        var image = TesseractOCR.Pix.Image.Create(gray.PixelWidth, gray.PixelHeight, 8);
        try
        {
            var data = image.GetData();
            int stride = checked(data.WordsPerLine * 4);
            var buffer = new byte[checked(stride * gray.PixelHeight)];
            gray.CopyPixels(buffer, stride, 0);
            System.Runtime.InteropServices.Marshal.Copy(buffer, 0, data.PixData, buffer.Length);
            if (BitConverter.IsLittleEndian) data.EndianByteSwap();
            image.XRes = image.YRes = 150;
            return image;
        }
        catch { image.Dispose(); throw; }
    }

    private static string JoinCharacters(string text)
    {
        static bool Cjk(char ch) => ch is >= '\u3040' and <= '\u30ff' or >= '\u3400' and <= '\u9fff';
        var output = new System.Text.StringBuilder();
        for (int i = 0; i < text.Length; i++)
        {
            if (char.IsControl(text[i])) continue;
            if (text[i] == ' ' && i > 0 && i + 1 < text.Length && Cjk(text[i - 1]) && Cjk(text[i + 1])) continue;
            output.Append(text[i]);
        }
        return output.ToString().Trim();
    }
}
