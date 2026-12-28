using System.Diagnostics;
using System.Runtime.CompilerServices;

namespace Kazumi;

internal sealed record AvailableRoute(StreamChoice Choice, SourcePerformance Sample, TimeSpan Elapsed)
{
    internal string Quality => Sample.VideoHeight > 0 ? $"{Sample.VideoWidth} × {Sample.VideoHeight}" : "";
    internal string Timing => $"{Elapsed.TotalSeconds:0.0} 秒";
}

internal partial class SourcePlayback
{
    private sealed record Candidate(PlaySource Source, List<Episode>? Group = null);
    private static readonly SemaphoreSlim DecoderSlots = new(2);
    internal IReadOnlyList<CatalogEpisode> Directory { get; init; } = [];
    internal string? FailureHint { get; private set; }

    private PlaybackHeaders HeadersFor(PlaySource source)
    {
        if (source.Rule is not { } rule) return default;
        var item = library.Rules.Items.FirstOrDefault(x => x.Enabled && x.Name == rule.Name);
        if (item == null) return default;
        try
        {
            var client = new RuleClient(item.Json);
            return client.Host == rule.Host ? PlaybackHeaders.From(client) : default;
        }
        catch (InvalidDataException) { return default; }
    }

    private StreamChoice Choice(PlaySource source, ResolvedMedia url, List<Episode>? pending = null) =>
        new(source, url, pending, HeadersFor(source));

    internal virtual async Task<SourcePerformance?> CheckPicture(StreamChoice choice, long point, long length, CancellationToken ct)
    {
        int height = library.MaxStreamHeight;
        bool highest = library.PreferHighest;
        return await Task.Run(async () =>
        {
            await DecoderSlots.WaitAsync(ct);
            try
            {
                return await StreamProbe.Measure(choice.Media, ct, point, length, height, choice.Headers, highest);
            }
            finally { DecoderSlots.Release(); }
        }, CancellationToken.None).WaitAsync(ct);
    }

    private async IAsyncEnumerable<List<Candidate>> SearchBatches(int number, IEnumerable<RuleClient> clients,
        Action<RuleHit> collect, [EnumeratorCancellation] CancellationToken ct)
    {
        // Discovery may resume on a worker thread. Update the UI-owned suggestion list
        // only on the original dispatcher, including searches with no exact match.
        var hits = new System.Collections.Concurrent.ConcurrentQueue<RuleHit>();
        await foreach (var batch in Matches(number, clients, hits.Enqueue, ct))
        {
            Flush();
            var list = new List<Candidate>();
            foreach (var line in batch)
            {
                var group = line.Episodes(automatic: true);
                if (group.SingleOrDefault(e => e.Number == number)?.Primary is { } source)
                    list.Add(new(source, group));
            }
            if (list.Count > 0) yield return list;
        }
        Flush();

        void Flush()
        {
            while (!ct.IsCancellationRequested && hits.TryDequeue(out var hit)) collect(hit);
        }
    }

    // Prefer the first route of each provider. Two slow siblings must not prevent
    // the next provider from being checked. The same queue serves checks with or
    // without silent playback, including recovery on a running video.
    private static async IAsyncEnumerable<T> Race<T>(
        Func<CancellationToken, IAsyncEnumerable<List<Candidate>>> batches,
        Func<PlaySource, bool> accept, Func<Candidate, CancellationToken, Task<T?>> check,
        [EnumeratorCancellation] CancellationToken ct) where T : class
    {
        using var scope = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var token = scope.Token;
        var primary = new Queue<Candidate>();
        var extra = new Queue<Candidate>();
        int consecutivePrimary = 0;
        var tasks = new List<Task<(T? Result, long Finished)>>();
        await using var lists = batches(token).GetAsyncEnumerator(token);
        Task<bool>? next = null;
        bool more = true;
        try
        {
            while (more || tasks.Count > 0 || primary.Count > 0 || extra.Count > 0)
            {
                token.ThrowIfCancellationRequested();
                if (more && next == null && primary.Count < 4) next = lists.MoveNextAsync().AsTask();
                if (next?.IsCompleted == true)
                {
                    more = await next;
                    next = null;
                    if (more)
                    {
                        int rank = 0;
                        foreach (var item in lists.Current)
                            if (accept(item.Source)) (rank++ == 0 ? primary : extra).Enqueue(item);
                    }
                }
                while (tasks.Count < 3 && (primary.Count > 0 || extra.Count > 0 && (!more || tasks.Count < 2)))
                {
                    // A long provider list must not starve working second and third routes.
                    bool alternate = extra.Count > 0 && (primary.Count == 0 || consecutivePrimary >= 2);
                    consecutivePrimary = alternate ? 0 : consecutivePrimary + 1;
                    tasks.Add(Inspect((alternate ? extra : primary).Dequeue()));
                }
                if (!tasks.Any(t => t.IsCompleted))
                {
                    if (more && next == null && primary.Count < 4) continue;
                    if (next == null && tasks.Count == 0) break;
                    var waits = tasks.Cast<Task>();
                    await Task.WhenAny(next == null ? waits : waits.Append(next)).WaitAsync(token);
                }
                foreach (var task in tasks.Where(t => t.IsCompleted)
                    .OrderBy(t => t.IsCompletedSuccessfully ? t.Result.Finished : long.MaxValue).ToArray())
                {
                    tasks.Remove(task);
                    var (result, _) = await task;
                    token.ThrowIfCancellationRequested();
                    if (result != null) yield return result;
                }
            }
        }
        finally
        {
            scope.Cancel();
            if (next != null) try { await next; } catch (OperationCanceledException) { }
            foreach (var pending in tasks)
                try { await pending; } catch (OperationCanceledException) { }
        }

        async Task<(T?, long)> Inspect(Candidate item) => (await check(item, token), Stopwatch.GetTimestamp());
    }

    // Search and refresh saved routes concurrently. An already-known key can avoid a search,
    // but it must still belong to an enabled rule with the same origin and episode numbering.
    private async IAsyncEnumerable<List<Candidate>> Batches(Episode ep, bool switching, bool search,
        Action<RuleHit> collect, [EnumeratorCancellation] CancellationToken ct, IReadOnlyList<ResolvedLine>? selected)
    {
        if (selected != null)
        {
            // A manual title selection is confined to its confirmed rule and result.
            var confirmed = new List<Candidate>();
            foreach (var line in selected)
            {
                var group = line.Episodes();
                if (group.SingleOrDefault(e => e.Number == ep.Number)?.Primary is { } source)
                    confirmed.Add(new(source, group));
            }
            if (confirmed.Count > 0) yield return confirmed;
            yield break;
        }
        var clients = SourceDiscovery.Enabled(library, true).ToList();
        var saved = ep.Sources.Where(s => switching || s.CanProbe).ToArray();
        var direct = saved.Where(s => s.Rule == null).Select(s => new Candidate(s)).ToList();
        if (direct.Count > 0) yield return direct;
        var existing = saved.Where(s => s.Rule != null)
            .GroupBy(s => (s.Rule!.Name, s.Rule.Host, s.Rule.Key))
            .Select(g => (Client: clients.FirstOrDefault(c => c.Name == g.Key.Name && c.Host == g.Key.Host), Group: g.ToList()))
            .Where(pair => pair.Client != null).ToList();
        var unseen = clients.Where(c => !existing.Any(x => x.Client == c));
        bool maySearch = search;
        var stale = new HashSet<RuleClient>();
        var refreshed = new HashSet<RuleClient>();
        var queue = new Queue<(RuleClient? Client, List<PlaySource> Group)>(existing);
        var pending = new List<Task<List<Candidate>>>();
        await using var batches = SearchBatches(ep.Number, unseen, collect, ct).GetAsyncEnumerator(ct);
        Task<bool>? next = null;
        try
        {
            while (queue.Count > 0 || pending.Count > 0 || search)
            {
                ct.ThrowIfCancellationRequested();
                while (pending.Count < 3 && queue.TryDequeue(out var item))
                    pending.Add(Refresh(item.Client!, item.Group));
                if (search && next == null) next = batches.MoveNextAsync().AsTask();
                if (next != null && (next.IsCompleted || pending.Count == 0 ||
                    await Task.WhenAny(pending.Cast<Task>().Append(next)) == next))
                {
                    search = await next;
                    next = null;
                    if (search) yield return batches.Current;
                }
                else
                {
                    var completed = await Task.WhenAny(pending);
                    pending.Remove(completed);
                    var list = await completed;
                    if (list.Count > 0) yield return list;
                }
            }
        }
        finally
        {
            // MoveNext on the discovery iterator can still be reading the next provider.
            if (next != null) try { await next; } catch (OperationCanceledException) { }
        }

        // An obsolete detail key should not make a still-working provider disappear.
        // Do not guess a new mapping for a user-pinned episode.
        if (maySearch && stale.Except(refreshed).Any())
            await foreach (var list in SearchBatches(ep.Number, stale.Except(refreshed), collect, ct))
                yield return list;

        async Task<List<Candidate>> Refresh(RuleClient client, List<PlaySource> group)
        {
            List<Candidate> routes = [];
            try
            {
                using var lookup = CancellationTokenSource.CreateLinkedTokenSource(ct);
                lookup.CancelAfter(TimeSpan.FromSeconds(8));
                var lines = await FetchLines(client, group[0].Rule!.Key, lookup.Token).WaitAsync(lookup.Token);
                foreach (var s in group)
                {
                    var source = s with { Rule = s.Rule! with { WebPage = client.UseWebView } };
                    if (SourceLineup.Restore(source, lines, ep.Number) is { } current) routes.Add(new(current));
                    if (source.Rule.Manual) continue;
                    foreach (var other in PlaybackImage.OtherLines(source, lines, ep.Number))
                        routes.Add(new(other));
                }
            }
            catch (Exception ex) when (SourceDiscovery.Recoverable(ex)) { ct.ThrowIfCancellationRequested(); }
            if (routes.Count > 0) refreshed.Add(client);
            else if (group.Any(s => s.CanProbe)) stale.Add(client);
            return routes;
        }
    }

    // A closed menu and the playback startup each own their work. Never persist a route during probing.
    internal async IAsyncEnumerable<AvailableRoute> Reachable(Episode ep, long point, long length, PlaySource? playing,
        bool switching, Action<string> status, [EnumeratorCancellation] CancellationToken ct,
        IReadOnlyList<ResolvedLine>? selected = null)
    {
        var clock = Stopwatch.StartNew();
        int checkedCount = 0, opened = 0, hits = 0, shortClips = 0;
        var errors = new HashSet<string>();
        long expected = length > 0 ? length : ep.Duration > 0 ? ep.Duration :
            (Directory.FirstOrDefault(row => row.Number == ep.Number)?.Seconds ?? 0) * 1000L;
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var protectedSources = ep.Sources.Where(s => !s.CanProbe).ToArray();
        if (!switching) FailureHint = null;
        status("正在匹配可用来源");
        bool Accept(PlaySource source) =>
            (playing == null || !RecoveryGate.SameRoute(source, playing)) &&
            (switching || source.CanProbe && !protectedSources.Any(p => RecoveryGate.SameRoute(p, source))) &&
            seen.Add(source.Address);
        await foreach (var route in Race<AvailableRoute>(token => Batches(ep, switching, Automatic, hit =>
        {
            if (token.IsCancellationRequested) return;
            hits++;
            if (!switching && Suggestions.Count < 12) Suggestions.Add(hit);
        }, token, selected), Accept, Check, ct)) yield return route;
        if (!switching)
            FailureHint = shortClips > 0 && shortClips == opened ? "仅找到疑似提示短片，请切换来源或手动确认。" :
                opened > 0 ? "已取得播放地址，但未能出画。请检查媒体连接或切换来源。" :
                errors.Count == 1 ? $"{errors.Single()}，请切换来源或重试。" :
                checkedCount > 0 ? "已找到本集，未取得可用的视频地址。请换源或重试。" :
                hits > 0 ? "片名或集号无法唯一确认，请手动选择。" : "未匹配到本集，请换个片名搜索或检查规则。";

        async Task<AvailableRoute?> Check(Candidate candidate, CancellationToken token)
        {
            status($"正在检测第 {++checkedCount} 条线路");
            var source = candidate.Source;
            try
            {
                if (!source.Online && !File.Exists(source.Address)) return null;
                var url = await ResolveAddress(source, token, reason =>
                {
                    if (switching || token.IsCancellationRequested) return;
                    errors.Add(reason);
                    AddTrial(source, null, reason);
                });
                token.ThrowIfCancellationRequested();
                if (url == null) return null;
                opened++;
                status("已取得播放地址，正在检查首帧");
                var option = Choice(source, url, candidate.Group);
                var measure = await CheckPicture(option, point, point == 0 && source.Rule != null ? expected : length, token);
                token.ThrowIfCancellationRequested();
                // Some sites serve a three-second notice before the actual episode.
                // Without metadata, keep these out of automatic selection only.
                bool tiny = !switching && expected <= 0 && measure?.MediaDuration is > 0 and < 5000;
                if (source.Rule != null && (tiny || measure?.IsPlaceholder(expected) == true))
                {
                    shortClips++;
                    if (!switching) AddTrial(source, measure, tiny ? "不足 5 秒，请手动确认" : "视频过短");
                    return null;
                }
                if (!switching) AddTrial(source, measure, measure == null ? "未能出画" : "已出画");
                return measure == null ? null : new(option with { PictureVerified = true }, measure, clock.Elapsed);
            }
            catch (Exception ex) when (SourceDiscovery.Recoverable(ex)) { return null; }
        }
    }
}
