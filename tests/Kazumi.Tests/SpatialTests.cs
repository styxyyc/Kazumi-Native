using System.Buffers.Binary;
using Kazumi.Core;

internal static class SpatialTests
{
    private static void Require(bool condition, string test)
    {
        if (!condition) throw new Exception("2× spatial rendering: " + test);
    }

    internal static void Run()
    {
        var plan = new ScalePlan(35, 33, 24000d / 1001);
        Require(plan.Supported && plan.Pitch == 160 && plan.Lines == 64, "aligned pitch");
        Require(new ScalePlan(1280, 720, 30).Supported && new ScalePlan(720, 1280, 24).Supported, "SDR dimensions");
        foreach (var invalid in new ScalePlan[] { new(31, 32, 24), new(1281, 40, 24), new(1280, 721, 24),
            new(36, 46, 0), new(1280, 720, 60), new(35, 33, double.NaN), new(int.MaxValue, int.MaxValue, 24) })
            Require(!invalid.Supported, "invalid dimensions or cadence");
        int pitch = plan.Pitch / 4;
        const int fill = 0x3488af;
        var input = Enumerable.Repeat(0xff00ff, pitch * plan.Height).ToArray();
        for (int y = 0; y < plan.Height; y++) Array.Fill(input, fill, y * pitch, plan.Width);
        var frame = new int[plan.OutputWidth * plan.OutputHeight];
        SpatialUpscaler.Render(plan, input, frame);
        Require(frame.All(x => x == fill), "ignore row padding, preserve solid colour and borders");
        input[0] = input[pitch + 1] = input[1] = 0;
        input[pitch] = 0xffffff;
        SpatialUpscaler.Render(plan, input, frame);
        Require(frame[plan.OutputWidth + 1] == 0, "diagonal interpolation follows the dark line");
        var random = new Random(17);
        for (int i = 0; i < input.Length; ++i) input[i] = random.Next(0x1000000);
        SpatialUpscaler.Render(plan, input, frame);
        for (int y = 0; y < plan.Height; y++)
            for (int x = 0; x < plan.Width; x++)
                Require(frame[2*y*plan.OutputWidth + 2*x] == input[y*pitch + x], "original pixel changed");
        var second = Enumerable.Repeat(-1, frame.Length).ToArray();
        SpatialUpscaler.Render(plan, input, second);
        Require(frame.SequenceEqual(second), "stable parallel output");
        foreach (var pair in new[] { (Array.Empty<int>(), frame), (input, Array.Empty<int>()), (frame, frame) })
        {
            try
            {
                SpatialUpscaler.Render(plan, pair.Item1, pair.Item2);
                throw new Exception("Invalid frame accepted");
            }
            catch (ArgumentException) { }
        }
        byte[] profile = [.. "avcC"u8, 1, 100, 0, 31];
        byte[] sdr = [.. profile, .. "colrnclx"u8, 0, 1, 0, 1, 0, 1, 0];
        Require(ScalePlan.CompatibleMovie(profile) && ScalePlan.CompatibleMovie(sdr), "common AVC");
        foreach (byte[] extra in new byte[][] { "encv"u8.ToArray(), "sinf"u8.ToArray(), "mdcv"u8.ToArray(),
            "clli"u8.ToArray(), "dvcC"u8.ToArray(), "colr"u8.ToArray(), [.. "colrnclx"u8, 0, 9, 0, 16, 0, 9, 0] })
            Require(!ScalePlan.CompatibleMovie([.. profile, .. extra]), "protected or HDR clip");
        Require(!ScalePlan.CompatibleMovie([.. "avcC"u8, 1, 110, 0, 31]), "High 10");
        string path = Path.Combine(Path.GetTempPath(), $"Kazumi-test-{Guid.NewGuid():N}.mp4");
        try
        {
            byte[] movie = [0, 0, 0, 8, .. "mdat"u8, 0, 0, 0, 0, .. "moov"u8, .. sdr];
            BinaryPrimitives.WriteInt32BigEndian(movie.AsSpan(8), movie.Length - 8);
            File.WriteAllBytes(path, movie);
            Require(plan.AllowsFile(path), "skip media payload");
            File.WriteAllBytes(path, movie[..^1]);
            Require(!plan.AllowsFile(path), "incomplete moov");
            File.WriteAllBytes(path, [0, 0, 0, 1, .. "moov"u8, 0, 0, 0, 1, 0, 0, 0, 0]);
            Require(!plan.AllowsFile(path), "oversized extended atom");
        }
        finally { File.Delete(path); }
        Console.WriteLine("2× spatial rendering, source protection and colour guards passed.");
    }
}
