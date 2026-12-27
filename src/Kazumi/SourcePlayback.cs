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

    public async IAsyncEnumerable<StreamChoice> Options(Episode ep, double speed, Action<string> status, PlaySource? preferred,
        [EnumeratorCancellation] CancellationToken ct, IReadOnlyList<PlaySource>? excluded = null)
    {
        bool recovery = excluded != null;
        bool Skip(PlaySource source) => excluded?.Any(e => RecoveryGate.SameRoute(e, source)) == true;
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
                            lines = await client.EpisodesAsync(rule.Key, ct);
                            lookups.Add((client.Name, rule.Key), lines);
                        }
                        var refreshed = saved with { Rule = rule with { WebPage = client.UseWebView } };
                        if (library.ProbeSources && !rule.Manual)
                            alternate.AddRange(PlaybackImage.OtherLines(refreshed, lines, ep.Number).Take(6));
                        source = SourceLineup.Restore(refreshed, lines, ep.Number);
                    }
                    catch (Exception e) when (SourceDiscovery.Recoverable(e)) { continue; }
                }
            }
            if (source == null || Skip(source) || !seen.Add(source.Address)) continue;
            string? address = await Address(source, ct);
            ct.ThrowIfCancellationRequested();
            if (address != null) yield return new(source, address);
        }
        // Try other unambiguous lines for the same title before searching another provider.
        foreach (var backup in alternate)
        {
            ct.ThrowIfCancellationRequested();
            if (Skip(backup) || !seen.Add(backup.Address)) continue;
            status($"正在尝试 {backup.Description}");
            var address = await Address(backup, ct);
            ct.ThrowIfCancellationRequested();
            if (address != null) yield return new(backup, address);
        }
        if (!Automatic) yield break;
        status($"正在匹配第 {ep.Number} 集 · 仅查询已启用的来源");
        var remaining = clients.Where(c => !used.Contains(c.Name));
        await foreach (var batch in SourceDiscovery.MatchAsync(entry.Show, ep.Number, remaining,
            hit => { if (!recovery && Suggestions.Count < 8) Suggestions.Add(hit); }, ct))
        {
            var candidates = batch.Select(line => line.Episodes()).Select(group =>
                (group, source: group.Single(e => e.Number == ep.Number).Primary!))
                .Where(x => !Skip(x.source) && seen.Add(x.source.Address));
            foreach (var chunk in candidates.Chunk(3))
            {
                ct.ThrowIfCancellationRequested();
                status("正在检查候选线路");
                var results = await Task.WhenAll(chunk.Select(async x =>
                {
                    string? media = await Address(x.source, ct);
                    return media == null ? null : new StreamChoice(x.source, media, x.group);
                }));
                var choices = results.OfType<StreamChoice>().ToList();
                if (!recovery && choices.Count > 1 && library.ProbeSources)
                {
                    status("正在比较首帧和传输速度");
                    choices = await StreamProbe.OrderAsync(choices, speed, ct, (option, sample) =>
                        AddTrial(option.Source, sample, sample == null ? "未能出画" : sample.Shortfall(speed) ? "带宽可能不足" : "已出画"));
                }
                foreach (var item in choices)
                {
                    ct.ThrowIfCancellationRequested();
                    yield return item;
                }
            }
        }
    }

    internal virtual async Task<string?> Address(PlaySource source, CancellationToken ct)
    {
        if (source.Rule == null) return source.Address;
        try
        {
            var url = source.Rule.WebPage ? await WebMediaResolver.ResolveAsync(source.Address, root, ct) : source.Address;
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
        Action<StreamChoice, SourcePerformance?>? report = null)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(6));
        var samples = await Task.WhenAll(candidates.Select(async item => (item, score:
            await Task.Run(() => Measure(item.Playable, timeout.Token), CancellationToken.None))));
        ct.ThrowIfCancellationRequested();
        foreach (var (item, score) in samples) report?.Invoke(item, score);
        return samples.OrderBy(x => x.score == null)
            .ThenBy(x => x.score?.Shortfall(speed)).ThenBy(x => x.score?.Cost(speed)).Select(x => x.item).ToList();
    }

    // A dummy output counts decoded frames without displaying a second window or emitting audio.
    internal static async Task<SourcePerformance?> Measure(string url, CancellationToken ct)
    {
        try
        {
            ct.ThrowIfCancellationRequested();
            using var engine = new LibVLC("--vout=dummy", "--no-audio", "--no-osd", "--no-sub-autodetect-file",
                "--no-video-title-show", "--network-caching=500", "--no-spu", "--avcodec-hw=none");
            using var media = new Media(engine, new Uri(url, UriKind.Absolute));
            using var probe = new MediaPlayer(engine);
            var clock = Stopwatch.StartNew();
            if (!probe.Play(media)) return null;
            while (!ct.IsCancellationRequested && clock.Elapsed.TotalSeconds < 6)
            {
                await Task.Delay(60, ct).ConfigureAwait(false);
                var stats = media.Statistics;
                if (stats.DecodedVideo > 0)
                {
                    double seconds = clock.Elapsed.TotalSeconds;
                    var expected = media.Tracks.Where(x => x.TrackType == TrackType.Video).Select(x => (double)x.Bitrate).FirstOrDefault();
                    return new(seconds, Math.Max(stats.ReadBytes, stats.DemuxReadBytes) * 8.0 / seconds, expected);
                }
                if (probe.State is VLCState.Ended or VLCState.Error or VLCState.Stopped) return null;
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

    public CandidateRun(SourcePlayback sources, Episode episode, double speed, Action<string> status, PlaySource? preferred = null)
    {
        var token = stop.Token;
        stream = sources.Options(episode, speed, text =>
        {
            if (!token.IsCancellationRequested) status(text);
        }, preferred, token).GetAsyncEnumerator();
    }

    public async Task<StreamChoice?> NextAsync()
    {
        if (ended) return null;
        moving = stream.MoveNextAsync().AsTask();
        return await moving && !ended ? stream.Current : null;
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
