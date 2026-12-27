using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed partial class Episode
{
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? DanmakuCache { get; set; }

    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)]
    public int DanmakuOffset { get; set => field = Math.Clamp(value, -120000, 120000); }
}

public sealed partial class Library
{
    public DanmakuPreferences Danmaku { get; set => field = value ?? new(); } = new();
}

public sealed class DanmakuPreferences
{
    public bool Visible { get; set; } = true;
    public bool Remember { get; set; } = true;
    public bool OnlineEnabled { get; set; }
    public bool HideFixed { get; set; }
    public int FontSize { get; set => field = Math.Clamp(value, 12, 34); } = 18;
    public int Rows { get; set => field = Math.Clamp(value, 1, 18); } = 7;
    public int TravelSeconds { get; set => field = Math.Clamp(value, 4, 14); } = 7;
    public int OpacityPercent { get; set => field = Math.Clamp(value, 15, 100); } = 85;
    public string BlockedWords { get; set => field = value is null ? "" : value[..Math.Min(value.Length, 4096)]; } = "";

    internal string[] Keywords() => BlockedWords.Split([',', '，', '\n', '\r', '、'],
        StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
        .Distinct(StringComparer.OrdinalIgnoreCase).Take(80).ToArray();
}

public enum DanmakuMode { Scroll = 1, Bottom = 4, Top = 5 }
public sealed record DanmakuComment(long TimeMs, DanmakuMode Mode, int Color, string Text);

/// <summary>Deterministic lanes use media time. A paused clock has no effect on the positions.</summary>
public sealed class DanmakuTimeline
{
    public sealed class Placement(DanmakuComment comment, int lane, double width, long end)
    {
        public DanmakuComment Comment => comment;
        public int Lane => lane;
        public long End => end;
        public double Left(long now, double viewport, int travelMs) => comment.Mode == DanmakuMode.Scroll
            ? viewport * (1 - (now - comment.TimeMs) / (double)travelMs) : (viewport - width) / 2;
    }

    private readonly IReadOnlyList<DanmakuComment> comments;
    private readonly string[] blocked;
    private readonly bool hideFixed;
    private readonly double width;
    public int TravelMs { get; }
    private readonly Func<DanmakuComment, double> measure;
    private readonly List<Placement> active = [];
    private readonly (long Open, long Empty)[] lanes;
    private long? previous;
    private int next;

    public DanmakuTimeline(IReadOnlyList<DanmakuComment> comments, DanmakuPreferences style,
        double width, int rows, Func<DanmakuComment, double> measure)
    {
        this.comments = comments;
        this.measure = measure;
        this.width = Math.Max(1, width);
        lanes = new (long, long)[Math.Clamp(rows, 1, style.Rows)];
        TravelMs = style.TravelSeconds * 1000;
        hideFixed = style.HideFixed;
        blocked = style.Keywords();
    }

    private int LowerBound(long time)
    {
        int lo = 0, hi = comments.Count;
        while (lo < hi)
        {
            int mid = lo + (hi - lo) / 2;
            if (comments[mid].TimeMs < time) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    public IReadOnlyList<Placement> At(long time)
    {
        if (previous == time) return active;
        if (previous is not { } last || time < last || time - last > 1200)
        {
            active.Clear();
            Array.Clear(lanes);
            next = LowerBound(time - 2 * TravelMs);
        }
        previous = time;
        active.RemoveAll(p => time >= p.End);
        int limit = LowerBound(time + 1);
        // Cap work on a single frame, including a seek into an exceptionally dense file.
        next = Math.Max(next, limit - 1024);
        for (; next < limit; next++)
        {
            if (active.Count >= 96) { next = limit; break; }
            var comment = comments[next];
            bool scroll = comment.Mode == DanmakuMode.Scroll;
            if (hideFixed && !scroll) continue;
            for (int i = 0; i < lanes.Length; i++)
            {
                int row = comment.Mode == DanmakuMode.Bottom ? lanes.Length - 1 - i : i;
                var lane = lanes[row];
                if (comment.TimeMs < (scroll ? lane.Open : lane.Empty)) continue;
                if (blocked.Any(word => comment.Text.Contains(word, StringComparison.OrdinalIgnoreCase))) break;
                double length = Math.Clamp(measure(comment), 1, width);
                // All rolling lines travel at the same pixel speed. Reserve the lane until the tail
                // enters the viewport, or until the entire line exits for a subsequent fixed comment.
                long tail = (long)Math.Ceiling(TravelMs * length / width);
                long end = comment.TimeMs + (scroll ? TravelMs + tail : Math.Min(4500, TravelMs));
                long gap = (long)Math.Ceiling(TravelMs * 22 / width);
                lanes[row] = (scroll ? comment.TimeMs + tail + gap : end, end);
                if (end > time) active.Add(new(comment, row, length, end));
                break;
            }
        }
        return active;
    }
}
