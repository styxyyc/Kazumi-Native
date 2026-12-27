namespace Kazumi.Core;

public sealed partial class Library
{
    public bool FillVideo { get; set; }
    public int MaxStreamHeight
    {
        get;
        set => field = PlaybackImage.Heights.Contains(value) ? value : 0;
    }
}

public static class PlaybackImage
{
    public static ReadOnlySpan<int> Heights => [360, 480, 720, 1080, 1440, 2160, 0];
    public static string HeightLabel(int height) => height <= 0 ? "自动" : $"{height}p";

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
