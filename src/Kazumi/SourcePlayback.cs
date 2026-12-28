using System.Diagnostics;
using System.Runtime.CompilerServices;
using LibVLCSharp.Shared;

namespace Kazumi;

internal sealed record StreamChoice(PlaySource Source, ResolvedMedia Media, List<Episode>? Pending = null, PlaybackHeaders Headers = default)
{
    internal string Playable => Media.Url;
    internal bool PictureVerified { get; init; }
}

// The player owns a single enumerator per requested episode. Nothing is committed until the first picture.
internal partial class SourcePlayback(Library library, Entry entry, string root)
{
    public readonly List<RuleHit> Suggestions = [];
    internal readonly List<TrialReport> Trials = [];
    internal sealed record TrialReport(string Name, SourcePerformance? Sample, string Result);

    internal void AddTrial(PlaySource source, SourcePerformance? sample, string result)
    {
        if (Trials.Count >= 12) Trials.RemoveAt(0);
        Trials.Add(new(source.Description, sample, result));
    }
    public bool Automatic => !entry.Private && entry.Show.Id > 0 && library.AutoMatch;
    private readonly Dictionary<PlaySource, PlaySource> justConfirmed = [];

    public void Confirmed(IEnumerable<Episode> group)
    {
        foreach (var item in group.SelectMany(g => g.Sources).Where(x => x.Rule != null)) justConfirmed[item] = item;
    }

    private CancellationTokenSource? comparison;

    internal void StopComparison() => comparison?.Cancel();
    internal bool AllowProbe(PlaySource? source) => library.ProbeSources && Automatic && source?.CanProbe == true;

    internal virtual Task<List<SourceLine>> FetchLines(RuleClient client, string key, CancellationToken ct) =>
        client.EpisodesAsync(key, ct);

    public async IAsyncEnumerable<StreamChoice> Options(Episode ep, Action<string> status, PlaySource? preferred,
        [EnumeratorCancellation] CancellationToken ct, IReadOnlyList<PlaySource>? excluded = null,
        long point = 0, long previousDuration = 0, Func<bool>? visible = null, StreamChoice? verified = null)
    {
        bool recovery = excluded != null, raced = false;
        if (recovery && (preferred != null || !Automatic || !library.ProbeSources ||
            ep.Primary is { CanProbe: false })) yield break;
        bool Protected(PlaySource source) => ep.Sources.Any(e => !e.CanProbe && RecoveryGate.SameRoute(e, source));
        bool Skip(PlaySource source) => recovery && (!AllowProbe(source) || Protected(source) ||
            excluded!.Any(e => RecoveryGate.SameRoute(e, source)));
        if (!recovery) { Suggestions.Clear(); Trials.Clear(); FailureHint = null; }
        if (verified != null && !recovery)
        {
            ct.ThrowIfCancellationRequested();
            yield return verified;
        }
        else if (!recovery && preferred == null && Automatic && library.FastStart &&
            (ep.Primary == null || ep.Primary.CanProbe) && visible?.Invoke() != false)
        {
            using var active = CancellationTokenSource.CreateLinkedTokenSource(ct);
            comparison = active;
            try
            {
                await using var race = Reachable(ep, point, previousDuration, null, false, status, active.Token)
                    .GetAsyncEnumerator();
                while (!active.IsCancellationRequested && visible?.Invoke() != false)
                {
                    bool found;
                    try { found = await race.MoveNextAsync(); }
                    catch (OperationCanceledException) when (!ct.IsCancellationRequested) { break; }
                    if (!found) { raced = true; break; }
                    yield return race.Current.Choice;
                }
            }
            finally { if (comparison == active) comparison = null; }
            ct.ThrowIfCancellationRequested();
        }
        var clients = SourceDiscovery.Enabled(library, true).ToList();
        var used = new HashSet<string>();
        var alternate = new List<PlaySource>();
        var lookups = new Dictionary<(string Name, string Key), List<SourceLine>>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        // A completed race already checked every automatic route. An explicit file
        // or link saved as a fallback is opened only when the automatic routes fail.
        var ordered = ep.Sources.Where(s => !raced || !s.CanProbe).ToList();
        if (verified != null) seen.Add(verified.Source.Address);
        if (preferred != null && verified == null)
        {
            ordered.RemoveAll(preferred.SameAs);
            ordered.Insert(0, preferred);
        }
        foreach (var saved in ordered)
        {
            ct.ThrowIfCancellationRequested();
            if (recovery && !saved.CanProbe) continue;
            PlaySource? source = saved;
            if (saved.Rule is { } rule)
            {
                used.Add(rule.Name);
                var client = clients.FirstOrDefault(c => c.Name == rule.Name && c.Host == rule.Host);
                if (client == null) continue;
                if (recovery || !justConfirmed.ContainsKey(saved))
                {
                    status($"正在核对 {rule.Name} · {rule.Line}");
                    try
                    {
                        if (!lookups.TryGetValue((client.Name, rule.Key), out var lines))
                        {
                            using var lookup = CancellationTokenSource.CreateLinkedTokenSource(ct);
                            lookup.CancelAfter(TimeSpan.FromSeconds(7));
                            lines = await FetchLines(client, rule.Key, lookup.Token).WaitAsync(lookup.Token);
                            lookups.Add((client.Name, rule.Key), lines);
                        }
                        var refreshed = saved with { Rule = rule with { WebPage = client.UseWebView } };
                        if (preferred == null && Automatic && saved.CanProbe)
                            alternate.AddRange(PlaybackImage.OtherLines(refreshed, lines, ep.Number)
                                .Where(a => !Protected(a)).Take(6));
                        source = SourceLineup.Restore(refreshed, lines, ep.Number);
                    }
                    catch (Exception e) when (SourceDiscovery.Recoverable(e)) { continue; }
                }
            }
            if (source == null || Skip(source) || !seen.Add(source.Address)) continue;
            var address = await ResolveAddress(source, ct);
            ct.ThrowIfCancellationRequested();
            if (address == null) continue;
            yield return Choice(source, address);
        }
        // Try other unambiguous lines for the same title before searching another provider.
        foreach (var backup in alternate)
        {
            ct.ThrowIfCancellationRequested();
            if (Skip(backup) || !seen.Add(backup.Address)) continue;
            status($"正在尝试 {backup.Description}");
            var address = await ResolveAddress(backup, ct);
            ct.ThrowIfCancellationRequested();
            if (address != null) yield return Choice(backup, address);
        }
        if (!Automatic || raced) yield break;
        status($"正在匹配第 {ep.Number} 集 · 仅查询已启用的来源");
        var remaining = clients.Where(c => !used.Contains(c.Name));
        int checkedCount = 0;
        await foreach (var item in Race<StreamChoice>(token => SearchBatches(ep.Number, remaining, hit =>
        {
            if (!recovery && !token.IsCancellationRequested && Suggestions.Count < 8) Suggestions.Add(hit);
        }, token), source => !Skip(source) && !Protected(source) && seen.Add(source.Address), Resolve, ct))
            yield return item;

        async Task<StreamChoice?> Resolve(Candidate item, CancellationToken token)
        {
            status($"正在检查第 {++checkedCount} 条线路 · {item.Source.Description}");
            var media = await ResolveAddress(item.Source, token);
            return media == null ? null : Choice(item.Source, media, item.Group);
        }
    }

    internal virtual IAsyncEnumerable<List<ResolvedLine>> Matches(int episode, IEnumerable<RuleClient> clients,
        Action<RuleHit> collect, CancellationToken token) =>
        SourceDiscovery.MatchAsync(entry.Show, episode, clients, collect, token);

    private async Task<ResolvedMedia?> ResolveAddress(PlaySource source, CancellationToken ct,
        Action<string>? failed = null)
    {
        if (source.Rule == null) return await Address(source, ct);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(TimeSpan.FromSeconds(source.Rule.WebPage ? 16 : source.CanProbe ? 7 : 12));
        try
        {
            var result = await Address(source, limit.Token).WaitAsync(limit.Token);
            ct.ThrowIfCancellationRequested();
            if (result == null) failed?.Invoke("没有可用的公开媒体地址");
            return result;
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex) || ex is InvalidOperationException
            or System.Net.Sockets.SocketException or PlatformNotSupportedException or System.Runtime.InteropServices.COMException)
        {
            ct.ThrowIfCancellationRequested();
            failed?.Invoke(ex switch
            {
                OperationCanceledException or TimeoutException => source.Rule.WebPage ? "网页解析超时" : "媒体连接超时",
                HttpRequestException { HttpRequestError: HttpRequestError.NameResolutionError } => "无法解析站点域名",
                HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError } => "安全连接失败",
                HttpRequestException { StatusCode: { } code } => $"来源返回 HTTP {(int)code}",
                InvalidDataException => "未取得有效视频或清单",
                _ => source.Rule.WebPage ? "网页解析失败" : "无法连接媒体"
            });
            return null;
        }
    }

    internal virtual async Task<ResolvedMedia?> Address(PlaySource source, CancellationToken ct)
    {
        if (source.Rule == null) return new(source.Address);
        var headers = HeadersFor(source);
        var response = source.Rule.WebPage
            ? await WebMediaResolver.ResolveAsync(source.Address, root, headers, library.MaxStreamHeight, ct)
            : new ResolvedMedia(await WebMediaResolver.DirectAsync(source.Address, ct, headers: headers));
        return await response.PublicAsync(ct) ? response : null;
    }

    public Episode Commit(Episode requested, StreamChoice chosen)
    {
        if (chosen.Pending != null) entry.Bind(chosen.Pending, chosen.Source.Label, false);
        var item = entry.Find(requested.Number) ?? requested;
        item.Add(chosen.Source, true);
        if (chosen.Source.Rule is { } rule) library.LastGoodRule = rule.Name;
        if (entry.Show.Id != 0) library.Store(entry);
        return item;
    }
}

internal static class StreamProbe
{
    internal static Task<SourcePerformance?> Measure(string path, CancellationToken ct) => Measure(new ResolvedMedia(path), ct);

    // A dummy output counts decoded frames without displaying a second window or emitting audio.
    internal static async Task<SourcePerformance?> Measure(ResolvedMedia location, CancellationToken ct,
        long point = 0, long previousDuration = 0, int maxHeight = 0, PlaybackHeaders headers = default, bool highest = false)
    {
        try
        {
            ct.ThrowIfCancellationRequested();
            using var engine = new LibVLC(["--vout=dummy", "--no-audio", "--no-osd", "--no-sub-autodetect-file",
                "--no-video-title-show", "--network-caching=500", "--no-spu", "--avcodec-hw=none",
                .. PlaybackNetwork.VlcOptions(headers.UserAgent != null)]);
            using var media = location.Open(engine);
            if (point < 0 || point > 999_999_999_999L) return null;
            if (point > 0) media.AddOption(FormattableString.Invariant($":start-time={point / 1000d:F3}"));
            headers.Apply(media, maxHeight, highest);
            using var probe = new MediaPlayer(engine);
            bool sought = false;
            int beforeSeek = 0;
            ct.ThrowIfCancellationRequested();
            var clock = Stopwatch.StartNew();
            if (!probe.Play(media)) return null;
            while (!ct.IsCancellationRequested && clock.Elapsed.TotalSeconds < 6)
            {
                await Task.Delay(60, ct).ConfigureAwait(false);
                var stats = media.Statistics;
                if (probe.State is VLCState.Ended or VLCState.Error or VLCState.Stopped) return null;
                if (stats.DecodedVideo > beforeSeek)
                {
                    long time = probe.Time;
                    // Short warning clips sometimes decode before VLC reports duration.
                    // Wait briefly when a catalogue length is available to compare.
                    if (point == 0 && probe.Length <= 0 &&
                        clock.Elapsed.TotalSeconds < 1.2) continue;
                    if (point > 0)
                    {
                        if (!probe.IsSeekable || probe.Length <= 0) continue;
                        if (!SourcePerformance.Compatible(point, probe.Length, previousDuration)) return null;
                        if (!sought && (time < point - 2100 || time > point + 1600))
                        {
                            beforeSeek = stats.DecodedVideo;
                            probe.Time = point;
                            sought = true;
                            continue;
                        }
                        if (time < Math.Max(1, point - 350) || time > point + 1600) continue;
                    }
                    double seconds = clock.Elapsed.TotalSeconds;
                    var tracks = media.Tracks.Where(x => x.TrackType == TrackType.Video).ToArray();
                    var track = tracks.Length == 1 ? tracks[0] : tracks.FirstOrDefault(x => x.Id == probe.VideoTrack);
                    var expected = (double)track.Bitrate;
                    return new(seconds, Math.Max(stats.ReadBytes, stats.DemuxReadBytes) * 8.0 / seconds, expected)
                    {
                        MeasuredPosition = Math.Max(0, time), MediaDuration = probe.Length,
                        VideoWidth = (int)track.Data.Video.Width, VideoHeight = (int)track.Data.Video.Height
                    };
                }
            }
        }
        catch (Exception e) when (e is VLCException or UriFormatException or OperationCanceledException
            or DllNotFoundException or BadImageFormatException or InvalidOperationException) { }
        return null;
    }
}

// MoveNextAsync, cancellation and disposal must never overlap on an async iterator.
internal sealed class CandidateRun
{
    private readonly CancellationTokenSource stop = new();
    private readonly IAsyncEnumerator<StreamChoice> stream;
    private Task<bool>? moving;
    private bool ended;
    private long deadline;
    internal const int FirstFrameMs = 9500;
    private bool handoffGranted;
    internal long Remaining => deadline - Environment.TickCount64;
    internal void Extend() => deadline = Environment.TickCount64 + 30000;

    public CandidateRun(SourcePlayback sources, Episode episode, Action<string> status, PlaySource? preferred = null,
        long point = 0, long previousDuration = 0, Func<bool>? visible = null,
        IReadOnlyList<PlaySource>? excluded = null, int timeoutMs = 25000, StreamChoice? verified = null)
    {
        deadline = Environment.TickCount64 + timeoutMs;
        var token = stop.Token;
        stream = sources.Options(episode, text =>
        {
            if (!token.IsCancellationRequested) status(text);
        }, preferred, token, excluded, point, previousDuration, visible, verified).GetAsyncEnumerator();
    }

    public async Task<StreamChoice?> NextAsync()
    {
        if (ended) return null;
        if (Remaining <= 0) { Cancel(); throw new TimeoutException(); }
        moving = stream.MoveNextAsync().AsTask();
        try
        {
            bool found = await moving.WaitAsync(TimeSpan.FromMilliseconds(Math.Max(1, Remaining)), stop.Token);
            if (!found || ended) return null;
            var choice = stream.Current;
            // A verified route near the deadline still has to reopen in the visible
            // player. Allow the normal first-frame window just once per run.
            if (choice.PictureVerified && !handoffGranted && Remaining is > 0 and < FirstFrameMs)
            {
                handoffGranted = true;
                deadline = Environment.TickCount64 + FirstFrameMs;
            }
            return choice;
        }
        catch (TimeoutException) { Cancel(); throw; }
    }

    public async void Cancel()
    {
        if (ended) return;
        ended = true;
        stop.Cancel();
        try
        {
            if (moving != null) await moving;
        }
        catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException or NotSupportedException) { }
        finally
        {
            try { await stream.DisposeAsync(); }
            finally { stop.Dispose(); }
        }
    }
}
