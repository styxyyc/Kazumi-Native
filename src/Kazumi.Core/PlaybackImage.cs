namespace Kazumi.Core;

public sealed partial class Library
{
    public bool PreferHighest { get; set; }
    [System.Text.Json.Serialization.JsonIgnore]
    public int StreamPreference
    {
        get => MaxStreamHeight == 0 && PreferHighest ? PlaybackImage.Highest : MaxStreamHeight;
        set
        {
            PreferHighest = value == PlaybackImage.Highest;
            MaxStreamHeight = value;
        }
    }
    public bool FillVideo { get; set; }
    public int MaxStreamHeight
    {
        get;
        set => field = PlaybackImage.Heights.Contains(value) ? value : 0;
    }
}

public static class PlaybackImage
{
    public const int Highest = -1;
    public static ReadOnlySpan<int> Preferences => [0, Highest, 360, 480, 720, 1080, 1440, 2160];
    public static ReadOnlySpan<int> Heights => [360, 480, 720, 1080, 1440, 2160, 0];
    public static string HeightLabel(int height) => height == Highest ? "优先最高画质" : height <= 0 ? "自动" : $"{height}p";

    public static double Scale(double pixelWidth, double pixelHeight, int frameWidth, int frameHeight, bool crop)
    {
        if (frameWidth < 1 || frameHeight < 1 || !(pixelWidth > 0 && pixelHeight > 0)) return 0;
        var x = pixelWidth / frameWidth;
        var y = pixelHeight / frameHeight;
        return crop ? Math.Max(x, y) : Math.Min(x, y);
    }

    // VLC accepts a display aspect ratio as a crop, keeping the image centered without stretching it.
    public static string? Crop(bool fill, double width, double height)
    {
        if (!fill || !(width is >= 1 and <= 65536 && height is >= 1 and <= 65536)) return null;
        return FormattableString.Invariant($"{(int)Math.Round(width)}:{(int)Math.Round(height)}");
    }

    public static IEnumerable<PlaySource> OtherLines(PlaySource current, IReadOnlyList<SourceLine> lines, int number)
    {
        if (current.Rule == null) yield break;
        var rule = current.Rule;
        foreach (var line in lines)
        {
            if (line.Title == rule.Line || string.IsNullOrWhiteSpace(line.Title)) continue;
            var alternative = current with { Rule = rule with { Line = line.Title } };
            if (SourceLineup.Restore(alternative, lines, number) is { } resolved) yield return resolved;
        }
    }
}
