namespace Kazumi.Core;

public sealed record SourcePerformance(double FirstFrameSeconds, double DownloadBps, double VideoBps)
{
    public long MeasuredPosition { get; init; }
    public bool HasSample => DownloadBps > 0 && double.IsFinite(DownloadBps);
    public bool Shortfall(double speed) => HasSample && VideoBps > 0 && VideoBps * speed > DownloadBps;
    public double Cost(double speed)
    {
        if (!double.IsFinite(FirstFrameSeconds) || FirstFrameSeconds < 0) return double.PositiveInfinity;
        if (!HasSample) return FirstFrameSeconds + 2;
        var rate = VideoBps > 0 && double.IsFinite(VideoBps) ? VideoBps : 2_000_000;
        return FirstFrameSeconds + 3 * rate * speed / DownloadBps;
    }

    public static bool Compatible(long point, long currentDuration, long previousDuration) =>
        point >= 0 && currentDuration > 500 && currentDuration - 500 > point &&
        (previousDuration <= 0 || Math.Abs(currentDuration - previousDuration) <= Math.Max(3000, previousDuration * .03));
}

public sealed class StallWatch
{
    private readonly Queue<(long Start, long End)> recent = new();
    private long? start;
    public long Waiting(long now) => start.HasValue ? now - start.Value : 0;

    public bool Observe(bool buffering, long now)
    {
        while (recent.TryPeek(out var incident) && incident.End <= now - 30000) recent.Dequeue();
        if (!buffering)
        {
            if (start.HasValue && Waiting(now) >= 1000) recent.Enqueue((start.Value, now));
            start = null;
            return false;
        }
        start ??= now;
        long elapsed = Waiting(now);
        return elapsed >= 4000 || (elapsed >= 1500 &&
            elapsed + recent.Sum(x => x.End - Math.Max(now - 30000, x.Start)) >= 6000);
    }
}
