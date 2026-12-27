namespace Kazumi.Core;

/// <summary>Accept a backup only when it is displaying moving frames close to the stalled position.</summary>
public sealed class RecoveryGate(long target, long originalDuration)
{
    private long anchor = -1, last = -1;
    private int firstPicture;
    public static bool SameRoute(PlaySource a, PlaySource b)
    {
        if (a.SameAs(b) || a.Address == b.Address) return true;
        return a.Rule is { } r && b.Rule is { } s && r.Name == s.Name && r.Host == s.Host &&
            r.Line == s.Line && r.Key == s.Key;
    }

    public static long StartAt(long target) => Math.Max(0, target - 850);

    // Adaptive HLS may start on a preceding keyframe and report time in whole-second
    // steps with millisecond jitter. Observe the pre-roll, then allow a small overlap
    // at handoff so the clock cannot step over the entire acceptance interval.
    public bool Observe(long time, long duration, int displayed, bool playing, float cache)
    {
        if (!playing || time < 0 || displayed < 1 || !(cache >= 99) ||
            !SourcePerformance.Compatible(target, duration, originalDuration) ||
            time < target - 3500 || time > target + 750)
        {
            anchor = -1;
            return false;
        }
        bool rewind = time < last - 40;
        last = time;
        if (anchor < 0 || rewind || displayed < firstPicture)
        {
            anchor = time;
            firstPicture = displayed;
            return false;
        }
        return time >= target - 350 && time - anchor >= 170 && displayed - firstPicture >= 3;
    }
}
