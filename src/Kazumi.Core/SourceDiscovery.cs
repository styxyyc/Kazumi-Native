using System.Runtime.CompilerServices;

namespace Kazumi.Core;

public sealed record RuleSearchResult(RuleClient Client, List<MatchResult> Hits, string? Error = null)
{
    public bool VerificationRequired { get; init; }
}

public static class SourceDiscovery
{
    public static IEnumerable<RuleClient> Enabled(Library library, bool auto = false)
    {
        var installed = library.Rules.Items.Where(r => r.Enabled).DistinctBy(r => r.Name, StringComparer.OrdinalIgnoreCase);
        if (auto) installed = installed.OrderByDescending(r => r.Name == library.LastGoodRule);
        foreach (var item in installed)
        {
            RuleClient client;
            try { client = new RuleClient(item.Json); }
            catch (InvalidDataException) { continue; }
            if (client.Name == item.Name && client.CanExecute) yield return client;
        }
    }

    public static bool Recoverable(Exception ex) => ex is HttpRequestException or TimeoutException or InvalidDataException
        or OperationCanceledException or IOException or ArgumentException or System.Text.Json.JsonException;

    public static async Task<RuleSearchResult> SearchAsync(RuleClient client, string keyword, CancellationToken ct)
    {
        try
        {
            var hits = await client.SearchAsync(keyword, ct).ConfigureAwait(false);
            return new(client, hits);
        }
        catch (Exception e) when (Recoverable(e) && !ct.IsCancellationRequested)
        {
            if (e is RuleVerificationException)
                return new(client, [], "此来源需要先在网页完成验证。") { VerificationRequired = true };
            string message = e switch
            {
                HttpRequestException { StatusCode: System.Net.HttpStatusCode.Forbidden or System.Net.HttpStatusCode.Unauthorized }
                    => "网站拒绝访问，请换一个来源。",
                HttpRequestException { StatusCode: System.Net.HttpStatusCode.TooManyRequests } => "请求过于频繁，请稍后再试。",
                TimeoutException or OperationCanceledException => "网站响应超时。",
                InvalidDataException => "网页内容与规则不匹配。",
                _ => "请求失败，请检查来源或稍后重试。"
            };
            return new(client, [], message);
        }
    }

    public static async IAsyncEnumerable<List<ResolvedLine>> MatchAsync(Show show, int episode,
        IEnumerable<RuleClient> clients, Action<RuleHit>? collect = null,
        [EnumeratorCancellation] CancellationToken ct = default)
    {
        if (show.Id <= 0 || string.IsNullOrWhiteSpace(show.Title) || episode is < 1 or > 99999) yield break;
        using var scope = CancellationTokenSource.CreateLinkedTokenSource(ct);
        try
        {
            using var queue = clients.DistinctBy(x => x.Name).GetEnumerator();
            var pending = new List<Task<(List<RuleHit>, List<ResolvedLine>)>>();
            int started = 0;
            while (true)
            {
                ct.ThrowIfCancellationRequested();
                while (pending.Count < 3 && queue.MoveNext())
                {
                    int delay = started < 3 ? started * 180 : 0;
                    started++;
                    pending.Add(TryMatch(queue.Current, delay, scope.Token));
                }
                if (pending.Count == 0) break;
                var completed = await Task.WhenAny(pending).WaitAsync(ct).ConfigureAwait(false);
                pending.Remove(completed);
                var (hits, lines) = await completed.ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
                if (collect != null) foreach (var hit in hits) collect(hit);
                if (lines.Count > 0) yield return lines;
            }
        }
        finally { await scope.CancelAsync().ConfigureAwait(false); }

        async Task<(List<RuleHit>, List<ResolvedLine>)> TryMatch(RuleClient client, int delay, CancellationToken token)
        {
            List<RuleHit> hits = [];
            try
            {
                if (delay > 0) await Task.Delay(delay, token).ConfigureAwait(false);
                using var search = CancellationTokenSource.CreateLinkedTokenSource(token);
                search.CancelAfter(TimeSpan.FromSeconds(6));
                var results = await client.SearchAsync(show.Title, search.Token).ConfigureAwait(false);
                // A different public original title can recover a missing translation.
                // Never override an ambiguous result, a rejection or a challenge.
                if (results.Count == 0 && !string.IsNullOrWhiteSpace(show.Original) &&
                    !string.Equals(show.Title.Trim(), show.Original.Trim(), StringComparison.OrdinalIgnoreCase))
                    results = await client.SearchAsync(show.Original, search.Token).ConfigureAwait(false);
                search.Token.ThrowIfCancellationRequested();
                hits.AddRange(results.Take(8).Select(m => new RuleHit(client, m)));
                var match = SourceLineup.UniqueMatch(show, results);
                if (match == null || !client.IsTrustedMatch(match.Key)) return (hits, []);
                using var details = CancellationTokenSource.CreateLinkedTokenSource(token);
                details.CancelAfter(TimeSpan.FromSeconds(6));
                var response = await client.EpisodesAsync(match.Key, details.Token).ConfigureAwait(false);
                details.Token.ThrowIfCancellationRequested();
                var unique = response.GroupBy(l => l.Title).Where(g => g.Count() == 1);
                var resolved = new List<ResolvedLine>();
                foreach (var g in unique)
                {
                    var line = new SourceLineup(g.Single());
                    if (line.Find(episode) is { } anchor)
                        resolved.Add(new(new(client, match), line, line.Select(anchor, episode, false)));
                }
                return (hits, resolved);
            }
            catch (Exception e) when (Recoverable(e)) { return (hits, []); }
        }
    }
}
