using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Kazumi.Core;

public sealed partial class Library
{
    public bool BackgroundAudio { get; set; } = true;
    public bool TouchHold { get; set; } = true;
    public bool TouchSwipe { get; set; } = true;

    public int SkipSeconds
    {
        get;
        set => field = value is 5 or 10 or 15 or 30 ? value : 10;
    } = 10;

    public float DefaultSpeed
    {
        get;
        set => field = PlaybackTiming.Speeds.Contains(value) ? value : 1f;
    } = 1f;
}

public sealed partial class Entry
{
    // Durations are stored by work. A shorter special must never inherit an invalid interval.
    public int IntroSeconds { get; set; }
    public int OutroSeconds { get; set; }
}

/// <summary>Playback positions and durations are milliseconds. User adjustments are seconds.</summary>
public readonly struct PlaybackTiming
{
    public static ReadOnlySpan<float> Speeds => [.5f, .75f, 1, 1.25f, 1.5f, 1.75f, 2, 2.5f, 3];
    public long Duration { get; }
    public long Opening { get; }
    public long Transition { get; }

    public PlaybackTiming(long duration, int intro, int outro)
    {
        Duration = duration is > 0 and < 1_000_000_000_000 ? duration : 0;
        Opening = Fits(Duration, intro, 0) ? intro * 1000L : 0;
        Transition = Fits(Duration, (int)(Opening / 1000), outro) ? Duration - outro * 1000L : Duration;
    }

    public static bool Fits(long duration, int intro, int outro) =>
        intro is >= 0 and <= 3600 && outro is >= 0 and <= 3600 &&
        (intro + outro == 0 || duration > (intro + outro + 5) * 1000L);

    public long InitialPosition(long resumeAt, bool fromBeginning, bool switching)
    {
        if (fromBeginning) return 0;
        if (resumeAt > 0 || switching) return Math.Max(0, resumeAt);
        return Opening;
    }

    public int? Countdown(long position, float speed)
    {
        if (position < 0 || position >= Duration || speed is not (>= .25f and <= 4f)) return null;
        var remaining = (Transition - position) / (speed * 1000d);
        var window = Math.Min(8, (Transition - Opening) / (speed * 3000d));
        return remaining <= window ? Math.Max(0, (int)Math.Ceiling(remaining)) : null;
    }
}

public readonly record struct TransportRow(Episode? Item, string? Gap);

public static partial class TransportQueue
{
    [GeneratedRegex(@"^(?:第\s*|ep?\s*)?([0-9]{1,6})\s*(?:集|话|話|回)?$", RegexOptions.CultureInvariant | RegexOptions.IgnoreCase)]
    private static partial Regex NumberPattern();

    public static IEnumerable<TransportRow> Filter(IEnumerable<Episode> episodes, string query)
    {
        string text = query.Trim().Normalize(NormalizationForm.FormKC);
        var number = NumberPattern().Match(text);
        var exact = number.Success ? int.Parse(number.Groups[1].Value, CultureInfo.InvariantCulture) : -1;
        bool Contains(string value) => value.Normalize(NormalizationForm.FormKC)
            .Contains(text, StringComparison.OrdinalIgnoreCase);

        int previous = 0;
        foreach (var e in episodes)
        {
            if (text.Length == 0)
            {
                if (previous > 0 && e.Number > previous + 1)
                {
                    var gap = e.Number == previous + 2 ? $"第 {previous + 1} 集" : $"第 {previous + 1}–{e.Number - 1} 集";
                    yield return new(null, $"缺少{gap}，连播会在此停止");
                }
                previous = e.Number;
            }
            else if (exact >= 0 ? exact != e.Number : !Contains(e.Name) &&
                     !e.Sources.Any(s => !s.Online && Contains(Path.GetFileName(s.Address)))) continue;
            yield return new(e, null);
        }
    }
}
