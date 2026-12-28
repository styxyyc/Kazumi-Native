using System.Diagnostics;
using System.Net;
using System.Runtime.CompilerServices;
using LibVLCSharp.Shared;

namespace Kazumi;

internal sealed record StreamChoice(PlaySource Source, string Playable, List<Episode>? Pending = null);

// The player owns a single enumerator per requested episode. Nothing is committed until the first picture.
internal class SourcePlayback(Library library, Entry entry, string root)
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

    private async Task<List<StreamChoice>> Compare(List<StreamChoice> options, double speed,
        Action<string> status, long point, long length, CancellationToken ct, Func<bool>? visible)
    {
        if (options.Count < 2 || point is < 0 or > 999_999_999_999L || !library.ProbeSources || visible?.Invoke() == false) return options;
        status(point > 0 ? "正在续播位置比较候选线路" : "正在比较首帧和传输速度");
        using var work = CancellationTokenSource.CreateLinkedTokenSource(ct);
        comparison = work;
        try
        {
            return await StreamProbe.OrderAsync(options, speed, work.Token, (item, score) =>
            {
                string message = score == null ? point > 0 ? "续播点未确认" : "未能出画" :
                    score.Shortfall(speed) ? "带宽可能不足" : "已出画";
                if (point > 0) message += " · " + TimeSpan.FromMilliseconds(point).ToString(@"hh\:mm\:ss");
                AddTrial(item.Source, score, message);
            }, point, length, library.MaxStreamHeight);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return options; }
        finally { if (comparison == work) comparison = null; }
    }

    public async IAsyncEnumerable<StreamChoice> Options(Episode ep, double speed, Action<string> status, PlaySource? preferred,
        [EnumeratorCancellation] CancellationToken ct, IReadOnlyList<PlaySource>? excluded = null,
        long point = 0, long previousDuration = 0, Func<bool>? visible = null)
    {
        bool recovery = excluded != null;
        bool compare = preferred == null && Automatic && library.ProbeSources &&
            (ep.Primary == null || ep.Primary.CanProbe);
        if (recovery && !compare) yield break;
        bool Protected(PlaySource source) => ep.Sources.Any(e => !e.CanProbe && RecoveryGate.SameRoute(e, source));
        bool Skip(PlaySource source) => recovery && (!AllowProbe(source) || Protected(source) ||
            excluded!.Any(e => RecoveryGate.SameRoute(e, source)));
        if (!recovery) { Suggestions.Clear(); Trials.Clear(); }
        var clients = SourceDiscovery.Enabled(library, true).ToList();
        var used = new HashSet<string>();
        var alternate = new List<PlaySource>();
        var lookups = new Dictionary<(string Name, string Key), List<SourceLine>>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var ordered = ep.Sources.ToList();
        if (preferred != null)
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
            string? address = await ResolveAddress(source, ct);
            ct.ThrowIfCancellationRequested();
            if (address == null) continue;
            var savedChoice = new StreamChoice(source, address);
            if (recovery || !compare || !AllowProbe(source) || visible?.Invoke() == false || alternate.Count == 0)
            {
                yield return savedChoice;
                continue;
            }
            var group = new List<StreamChoice> { savedChoice };
            foreach (var other in alternate.Where(a => a.Rule?.Name == source.Rule?.Name &&
                a.Rule?.Key == source.Rule?.Key && !seen.Contains(a.Address)).Take(2))
            {
                if (visible?.Invoke() == false || !AllowProbe(other)) break;
                if (!seen.Add(other.Address)) continue;
                string? playable = await ResolveAddress(other, ct);
                ct.ThrowIfCancellationRequested();
                if (playable != null) group.Add(new(other, playable));
            }
            foreach (var choice in await Compare(group, speed, status, point, previousDuration, ct, visible))
            {
                ct.ThrowIfCancellationRequested();
                yield return choice;
            }
        }
        // Try other unambiguous lines for the same title before searching another provider.
        foreach (var backup in alternate)
        {
            ct.ThrowIfCancellationRequested();
            if (Skip(backup) || !seen.Add(backup.Address)) continue;
            status($"正在尝试 {backup.Description}");
            var address = await ResolveAddress(backup, ct);
            ct.ThrowIfCancellationRequested();
            if (address != null) yield return new(backup, address);
        }
        if (!Automatic) yield break;
        status($"正在匹配第 {ep.Number} 集 · 仅查询已启用的来源");
        var remaining = clients.Where(c => !used.Contains(c.Name));
        await foreach (var choices in ResolveMatches(ep.Number, remaining, recovery,
            source => !Skip(source) && !Protected(source) && seen.Add(source.Address), compare, status, ct))
        {
            var orderedChoices = !recovery && compare && choices.All(x => AllowProbe(x.Source))
                ? await Compare(choices, speed, status, point, previousDuration, ct, visible)
                : choices;
            foreach (var item in orderedChoices)
            {
                ct.ThrowIfCancellationRequested();
                yield return item;
            }
        }
    }

    internal virtual IAsyncEnumerable<List<ResolvedLine>> Matches(int episode, IEnumerable<RuleClient> clients,
        Action<RuleHit> collect, CancellationToken token) =>
        SourceDiscovery.MatchAsync(entry.Show, episode, clients, collect, token);

    // A provider can list many variations of the same slow page. Keep one slot for the
    // next provider and consume completed pages rather than blocking on a whole batch.
    private async IAsyncEnumerable<List<StreamChoice>> ResolveMatches(int episode, IEnumerable<RuleClient> remaining,
        bool recovery, Func<PlaySource, bool> accept, bool compare, Action<string> status,
        [EnumeratorCancellation] CancellationToken ct)
    {
        using var work = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var token = work.Token;
        var pending = new List<Task<StreamChoice?>>();
        var primary = new Queue<(PlaySource Source, List<Episode> Group)>();
        var extra = new Queue<(PlaySource Source, List<Episode> Group)>();
        await using var batches = Matches(episode, remaining, hit =>
        {
            if (!recovery && !token.IsCancellationRequested && Suggestions.Count < 8) Suggestions.Add(hit);
        }, token).GetAsyncEnumerator(token);
        Task<bool>? next = null;
        bool more = true;
        int checkedCount = 0;
        try
        {
            while (more || pending.Count > 0 || primary.Count + extra.Count > 0)
            {
                token.ThrowIfCancellationRequested();
                if (more && next == null && primary.Count < 3)
                    next = batches.MoveNextAsync().AsTask();
                if (next?.IsCompleted == true)
                {
                    more = await next;
                    next = null;
                    if (more)
                    {
                        int rank = 0;
                        foreach (var line in batches.Current)
                        {
                            var group = line.Episodes(automatic: true);
                            var source = group.Single(e => e.Number == episode).Primary!;
                            if (!accept(source)) continue;
                            (rank++ == 0 ? primary : extra).Enqueue((source, group));
                        }
                    }
                    continue;
                }
                while (pending.Count < 3 && (primary.Count > 0 || extra.Count > 0 && (!more || pending.Count < 2)))
                {
                    var item = (primary.Count > 0 ? primary : extra).Dequeue();
                    status($"正在检查第 {++checkedCount} 条线路 · {item.Source.Description}");
                    pending.Add(Resolve(item.Source, item.Group));
                }
                if (pending.Count == 0 && next == null) break;
                if (!pending.Any(t => t.IsCompleted))
                {
                    var waits = pending.Cast<Task>();
                    await Task.WhenAny(next == null ? waits : waits.Append(next)).WaitAsync(token);
                }
                // Only explicitly enabled comparisons get a short coalescing window.
                if (compare && !recovery && pending.Count > 1 &&
                    pending.Any(t => t.IsCompletedSuccessfully && t.Result != null) && pending.Any(t => !t.IsCompleted))
                {
                    await Task.WhenAny(Task.WhenAll(pending), Task.Delay(350, token));
                    token.ThrowIfCancellationRequested();
                }
                var ready = new List<StreamChoice>();
                foreach (var done in pending.Where(t => t.IsCompleted).ToArray())
                {
                    pending.Remove(done);
                    if (await done is { } choice) ready.Add(choice);
                }
                if (ready.Count > 0) yield return ready;
            }
        }
        finally
        {
            work.Cancel();
            // Only dispose the enumerator after any in-flight MoveNext has finished.
            if (next != null)
                try { await next; } catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        }

        async Task<StreamChoice?> Resolve(PlaySource source, List<Episode> group)
        {
            string? media = await ResolveAddress(source, token);
            return media == null ? null : new(source, media, group);
        }
    }

    private async Task<string?> ResolveAddress(PlaySource source, CancellationToken ct)
    {
        if (source.Rule == null) return await Address(source, ct);
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(TimeSpan.FromSeconds(source.CanProbe ? 7 : 12));
        try { return await Address(source, limit.Token).WaitAsync(limit.Token); }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex))
        {
            ct.ThrowIfCancellationRequested();
            return null;
        }
    }

    internal virtual async Task<string?> Address(PlaySource source, CancellationToken ct)
    {
        if (source.Rule == null) return source.Address;
        try
        {
            var url = source.Rule.WebPage ? await WebMediaResolver.ResolveAsync(source.Address, root, ct)
                : await WebMediaResolver.DirectAsync(source.Address, ct);
            if (!RuleClient.PublicHttps(url, out var uri) || uri == null) return null;
            var addresses = await Dns.GetHostAddressesAsync(uri.IdnHost, ct);
            return addresses.Length > 0 && addresses.All(RuleClient.PublicAddress) ? uri.AbsoluteUri : null;
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex) || ex is InvalidOperationException
            or System.Net.Sockets.SocketException or PlatformNotSupportedException or System.Runtime.InteropServices.COMException)
        { return null; }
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
    public static async Task<List<StreamChoice>> OrderAsync(List<StreamChoice> candidates, double speed, CancellationToken ct,
        Action<StreamChoice, SourcePerformance?>? report = null, long point = 0, long previousDuration = 0, int maxHeight = 0)
    {
        // A fresh extraction can spend several seconds loading native plugins. Measure()
        // starts each six-second sample only once its decoder is ready. A user cancellation
        // still prevents opening the input, even if it happened during initialization.
        ct.ThrowIfCancellationRequested();
        var samples = await Task.WhenAll(candidates.Select(async item => (item, score:
            await Task.Run(() => Measure(item.Playable, ct, point, previousDuration, maxHeight), CancellationToken.None))));
        ct.ThrowIfCancellationRequested();
        foreach (var (item, score) in samples) report?.Invoke(item, score);
        return samples.OrderBy(x => x.score == null)
            .ThenBy(x => x.score?.Shortfall(speed)).ThenBy(x => x.score?.Cost(speed)).Select(x => x.item).ToList();
    }

    // A dummy output counts decoded frames without displaying a second window or emitting audio.
    internal static async Task<SourcePerformance?> Measure(string url, CancellationToken ct,
        long point = 0, long previousDuration = 0, int maxHeight = 0)
    {
        try
        {
            ct.ThrowIfCancellationRequested();
            using var engine = new LibVLC("--vout=dummy", "--no-audio", "--no-osd", "--no-sub-autodetect-file",
                "--no-video-title-show", "--network-caching=500", "--no-spu", "--avcodec-hw=none");
            using var media = new Media(engine, new Uri(url, UriKind.Absolute));
            if (point < 0 || point > 999_999_999_999L) return null;
            if (point > 0) media.AddOption(FormattableString.Invariant($":start-time={point / 1000d:F3}"));
            if (maxHeight > 0) media.AddOption($":adaptive-maxheight={maxHeight}");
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
                    var expected = media.Tracks.Where(x => x.TrackType == TrackType.Video).Select(x => (double)x.Bitrate).FirstOrDefault();
                    return new(seconds, Math.Max(stats.ReadBytes, stats.DemuxReadBytes) * 8.0 / seconds, expected)
                    { MeasuredPosition = Math.Max(0, time) };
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
    internal long Remaining => deadline - Environment.TickCount64;
    internal void Extend() => deadline = Environment.TickCount64 + 30000;

    public CandidateRun(SourcePlayback sources, Episode episode, double speed, Action<string> status, PlaySource? preferred = null,
        long point = 0, long previousDuration = 0, Func<bool>? visible = null,
        IReadOnlyList<PlaySource>? excluded = null, int timeoutMs = 30000)
    {
        deadline = Environment.TickCount64 + timeoutMs;
        var token = stop.Token;
        stream = sources.Options(episode, speed, text =>
        {
            if (!token.IsCancellationRequested) status(text);
        }, preferred, token, excluded, point, previousDuration, visible).GetAsyncEnumerator();
    }

    public async Task<StreamChoice?> NextAsync()
    {
        if (ended) return null;
        if (Remaining <= 0) { Cancel(); throw new TimeoutException(); }
        moving = stream.MoveNextAsync().AsTask();
        try
        {
            bool found = await moving.WaitAsync(TimeSpan.FromMilliseconds(Math.Max(1, Remaining)), stop.Token);
            return found && !ended ? stream.Current : null;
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
