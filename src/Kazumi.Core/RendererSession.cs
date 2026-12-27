namespace Kazumi.Core;

public enum RendererState { Unknown, Loading, Playing, Paused, Stopped }

/// One consent covers exactly one URL on one identified receiver, never the next episode.
public sealed class RendererSession(RendererClient client, RendererDevice device, Uri media) : IDisposable
{
    private LocalVideoShare? Video { get; init; }
    public bool Local => Video != null;
    public static RendererSession FromLocal(RendererClient client, RendererDevice device, string file)
    {
        var video = LocalVideoShare.Start(device, file);
        return new(client, device, video.Address) { Video = video };
    }

    public void Dispose()
    {
        Active = false;
        Video?.Dispose();
    }

    private readonly SemaphoreSlim gate = new(1, 1);
    private int failures;
    private bool attempted;
    public RendererDevice Device => device;
    public RendererState State { get; private set; }
    public bool Active { get; private set; }
    public bool Replaced { get; private set; }
    public bool Unavailable { get; private set; }
    public long Position { get; private set; }
    public bool PositionKnown { get; private set; }
    public long Duration { get; private set; }
    public string? Issue { get; private set; }
    public bool Playing => State is RendererState.Playing or RendererState.Loading;

    public async Task StartAsync(long resume, long length, CancellationToken ct)
    {
        if (attempted) throw new InvalidOperationException("请重新确认投屏。");
        attempted = true;
        ct.ThrowIfCancellationRequested();
        if (Video != null) await client.SetLocalMediaAsync(device, Video, ct);
        else await client.SetMediaAsync(device, media, ct);
        ct.ThrowIfCancellationRequested();
        try { await client.PlayAsync(device, ct); }
        catch (Exception ex) when (RendererClient.Failure(ex) && !ct.IsCancellationRequested)
        {
            throw new InvalidDataException("设备已收到网址，但没有确认播放。请先查看电视状态。");
        }
        ct.ThrowIfCancellationRequested();
        State = RendererState.Playing;
        Duration = Math.Max(0, length);
        Active = true;
        if (resume >= 2000 && resume < length - 1000)
        {
            await SeekAsync(resume, ct);
            if (Active && !Unavailable && Issue != null) Issue = "已开始投屏，电视没有确认续播位置。";
        }
    }

    // All control operations recheck TrackURI. A TV is shared and may now be playing someone else's content.
    private async Task<bool> VerifyAsync(CancellationToken ct)
    {
        if (Video is { Active: false })
        {
            Active = false;
            Issue = "本地共享已结束，请重新确认投屏。";
            return false;
        }
        var info = await client.PositionAsync(device, ct);
        ct.ThrowIfCancellationRequested();
        if (info.Identity is "" or "NOT_IMPLEMENTED")
        {
            Issue = "暂时无法核对电视上的视频，已暂停控制。";
            Unavailable = true;
            return false;
        }
        if (!Uri.TryCreate(info.Identity, UriKind.Absolute, out var current) ||
            !string.Equals(current.AbsoluteUri, media.AbsoluteUri, StringComparison.Ordinal))
        {
            Dispose();
            Replaced = true;
            Issue = "电视已切换到其他内容，已断开控制。";
            return false;
        }
        if (info.Duration is > 0) Duration = info.Duration.Value;
        // Receivers often report zero immediately after stopping. Keep the last confirmed time in that case.
        if (info.Position is long elapsed && (elapsed > 0 || State == RendererState.Loading || Position == 0))
        {
            Position = Duration > 0 ? Math.Min(Duration, elapsed) : elapsed;
            PositionKnown = true;
        }
        return true;
    }

    public async Task RefreshAsync(CancellationToken ct)
    {
        if (!Active || !await gate.WaitAsync(0, ct)) return;
        try
        {
            if (!await VerifyAsync(ct)) return;
            var status = await client.StateAsync(device, ct);
            ct.ThrowIfCancellationRequested();
            State = status;
            if (Unavailable) Issue = null;
            Unavailable = false;
            failures = 0;
        }
        catch (Exception e) when (RendererClient.Failure(e) && !ct.IsCancellationRequested)
        {
            if (++failures >= 2)
            {
                Unavailable = true;
                Issue = RendererClient.Message(e);
            }
        }
        finally { gate.Release(); }
    }

    public Task PlayAsync(bool play, CancellationToken ct) => CommandAsync(async () =>
    {
        if (play) await client.PlayAsync(device, ct);
        else await client.PauseAsync(device, ct);
        State = play ? RendererState.Playing : RendererState.Paused;
    }, ct);

    public Task SeekAsync(long target, CancellationToken ct) => CommandAsync(async () =>
    {
        if (Duration <= 1000) throw new InvalidDataException("电视暂未提供可跳转的时长。");
        long value = Math.Clamp(target, 0, Math.Min(Duration - 1000, 359999000));
        await client.SeekAsync(device, value, ct);
        Position = value / 1000 * 1000;
        PositionKnown = true;
    }, ct);

    public Task StopAsync(CancellationToken ct) => CommandAsync(async () =>
    {
        await client.StopAsync(device, ct);
        Dispose();
        State = RendererState.Stopped;
    }, ct);

    private async Task CommandAsync(Func<Task> send, CancellationToken ct)
    {
        await gate.WaitAsync(ct);
        try
        {
            if (!Active || !await VerifyAsync(ct)) return;
            ct.ThrowIfCancellationRequested();
            await send();
            failures = 0;
            Unavailable = false;
            Issue = null;
        }
        catch (Exception e) when (RendererClient.Failure(e) && !ct.IsCancellationRequested)
        {
            Issue = RendererClient.Message(e);
        }
        finally { gate.Release(); }
    }
}
