using System.IO;
using System.Net.Http;
using Kazumi;
using Kazumi.Core;

public static class WebMediaSmoke
{
    private static readonly HttpClient Public = RuleClient.CreatePlaybackClient();

    private static async Task<string> InspectManifest(string url, PlaybackHeaders headers, CancellationToken ct, int depth = 0)
    {
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        if (depth == 0) limit.CancelAfter(TimeSpan.FromSeconds(15));
        ct = limit.Token;
        if (depth > 2 || !RuleClient.PlaybackHttps(url, out var target))
            throw new InvalidDataException("Invalid playlist target");
        for (int hop = 0; hop < 4; hop++)
        {
            using var get = headers.Get(target);
            using var response = await Public.SendAsync(get, HttpCompletionOption.ResponseHeadersRead, ct);
            if (response.Headers.Location is { } next && (int)response.StatusCode is >= 300 and < 400 &&
                Uri.TryCreate(target, next, out var moved) && RuleClient.PlaybackHttps(moved.AbsoluteUri, out _))
            { target = moved; continue; }
            response.EnsureSuccessStatusCode();
            if (response.Content.Headers.ContentType?.MediaType?.StartsWith("video/") == true) return "video headers " + response.Content.Headers.ContentLength;
            if (response.Content.Headers.ContentLength > 2 * 1024 * 1024)
            {
                if (await WebMediaResolver.IsVideoContainerAsync(response.Content, ct)) return "container header " + response.Content.Headers.ContentLength;
                throw new InvalidDataException("Unexpected type.");
            }
            await response.Content.LoadIntoBufferAsync(2 * 1024 * 1024, ct);
            string playlist = await response.Content.ReadAsStringAsync(ct);
            if (!playlist.TrimStart('\uFEFF',' ','\r','\n').StartsWith("#EXTM3U", StringComparison.Ordinal))
                throw new InvalidDataException("Not HLS");
            var lines = playlist.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
            var heights = lines.Where(l => l.StartsWith("#EXT-X-STREAM-INF:"))
                .Select(l => System.Text.RegularExpressions.Regex.Match(l, @"RESOLUTION=\d+x\d+").Value).ToList();
            if (heights.Count > 0)
            {
                var variant = lines.SkipWhile(line => !line.StartsWith("#EXT-X-STREAM-INF:")).Skip(1)
                    .First(line => !line.StartsWith('#'));
                var child = new Uri(target, variant);
                return "master " + heights.Count + " variants " + string.Join(' ', heights) + " / " +
                    await InspectManifest(child.AbsoluteUri, headers, ct, depth + 1);
            }
            var durations = lines.Where(line => line.StartsWith("#EXTINF:")).ToList();
            if (durations.Count < 1) throw new InvalidDataException("Empty HLS");
            double seconds = durations.Sum(line => double.TryParse(line[8..].Split(',')[0],
                System.Globalization.CultureInfo.InvariantCulture, out var value) ? value : 0);
            string status = "unavailable";
            var first = lines.SkipWhile(line => !line.StartsWith("#EXTINF:")).Skip(1).FirstOrDefault(line => !line.StartsWith('#'));
            if (first != null && Uri.TryCreate(target, first, out var asset) && RuleClient.PlaybackHttps(asset.AbsoluteUri, out _))
            {
                using var check = headers.Get(asset);
                check.Method = HttpMethod.Head;
                try
                {
                    using var header = await Public.SendAsync(check, HttpCompletionOption.ResponseHeadersRead, ct);
                    status = ((int)header.StatusCode).ToString();
                }
                catch (Exception ex) when (SourceDiscovery.Recoverable(ex)) { status = "unknown"; }
            }
            return $"{durations.Count} segments, {seconds:0} s, HEAD {status}";
        }
        throw new InvalidDataException("Redirect limit");
    }

    // Opt-in public catalogue check. No personal data, no playback or segment downloads.
    internal static async Task Pages(string root, string[] rules)
    {
        var show = new Show(328313, "世界顶尖的暗杀者转生为异世界贵族");
        var repo = new RuleBookRepository(RuleBookRepository.Default);
        using var scope = new CancellationTokenSource(TimeSpan.FromMinutes(3));
        var ct = scope.Token;
        var index = await repo.IndexAsync(ct);
        using var slots = new SemaphoreSlim(3);
        bool catalog = rules.Contains("--catalog");
        bool diagnostic = rules.Contains("--diagnose");
        var selection = rules.FirstOrDefault(x => x.StartsWith("--line="));
        int chosen = selection == null ? 0 : int.Parse(selection[7..], System.Globalization.CultureInfo.InvariantCulture);
        if (chosen is < 0 or > 50) throw new ArgumentException("Invalid line index");
        rules = rules.Where(s => s != "--diagnose" && s != selection).ToArray();
        if (catalog) rules = rules.Length == 1 ? index.Items.Select(x => x.Name).ToArray() : rules.Where(s => s != "--catalog").ToArray();
        using var search = new SemaphoreSlim(3);
        async Task Provider(string name)
        {
            await search.WaitAsync(ct);
            try { await Test(name); }
            catch (Exception ex) when (catalog && (SourceDiscovery.Recoverable(ex) || ex is InvalidOperationException))
            { Console.WriteLine($"{name}: {ex.GetType().Name} {(ex is HttpRequestException failure ? failure.StatusCode : null)}"); }
            finally { search.Release(); }
        }
        async Task Test(string name)
        {
            var item = index.Items.First(x => x.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
            var draft = await repo.DownloadAsync(item, ct);
            var client = new RuleClient(draft.Json);
            var found = await client.SearchAsync(show.Title, ct);
            var hit = SourceLineup.UniqueMatch(show, found);
            if (hit == null) { Console.WriteLine($"{name}: no single exact title, {found.Count} hits"); if (catalog) return; throw new Exception("Missing title"); }
            var lines = await client.EpisodesAsync(hit.Key, ct);
            Console.WriteLine($"{name} v{item.Version}: {lines.Count} lists, {lines.Sum(l => l.Episodes.Count)} entries");
            var selected = chosen > 0 ? lines.Skip(chosen - 1).Take(1) : lines.Take(catalog ? 8 : 3);
            var tests = selected.SelectMany(l => (catalog ? new[] { 1 } : [1, 2]).Select(n => Check(new SourceLineup(l), n)));
            var valid = await Task.WhenAll(tests);
            if (!catalog && (!valid.Contains(1) || !valid.Contains(2))) throw new Exception(name + " did not resolve both episodes");
            async Task<int> Check(SourceLineup line, int ep)
            {
                var label = $"{name} {line.Name} E{ep}";
                var video = line.Find(ep);
                if (video == null) return 0;
                await slots.WaitAsync(ct);
                var sw = System.Diagnostics.Stopwatch.StartNew();
                try
                {
                    var headers = PlaybackHeaders.From(client);
                    using var trace = diagnostic ? new HttpClient(new RequestTrace(label)) : null;
                    var response = !client.UseWebView ? new ResolvedMedia(
                        await WebMediaResolver.DirectAsync(video.Source.Url, ct, trace, headers))
                        : trace == null ? await WebMediaResolver.ResolveAsync(video.Source.Url, root, headers, 0, ct)
                        : await WebMediaResolver.ResolveCoreAsync(video.Source.Url, root, trace, headers, 0, ct);
                    if (!RuleClient.PlaybackHttps(response.Url, out _)) throw new InvalidDataException();
                    var ms = sw.ElapsedMilliseconds;
                    if (response.Playlist != null)
                    {
                        Console.WriteLine($"{label}: validated in-memory POST manifest in {ms} ms");
                        return ep;
                    }
                    var summary = await InspectManifest(response.Url, headers, ct);
                    Console.WriteLine($"{label}: media validated in {ms} ms, reopened {summary}");
                    return ep;
                }
                catch (Exception ex) when (SourceDiscovery.Recoverable(ex) || ex is InvalidOperationException or UriFormatException)
                {
                    Console.WriteLine($"{label}: {ex.GetType().Name} {(ex is HttpRequestException failure ? failure.StatusCode : null)} after {sw.ElapsedMilliseconds} ms");
                    return 0;
                }
                finally { slots.Release(); }
            }
        }
        await Task.WhenAll((rules.Length == 0 ? ["mifun", "DM84"] : rules).Select(Provider));
    }

    // Anonymous diagnostics for the public sample: report phase, elapsed time and
    // status only. Do not log hosts, signed addresses, payloads or request headers.
    private sealed class RequestTrace(string label) : HttpMessageHandler
    {
        private readonly Dictionary<string, int> origins = new(StringComparer.OrdinalIgnoreCase);
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var url = request.RequestUri!;
            if (!origins.TryGetValue(url.Authority, out var site)) origins[url.Authority] = site = origins.Count + 1;
            using var clone = new HttpRequestMessage(request.Method, url);
            foreach (var h in request.Headers) clone.Headers.TryAddWithoutValidation(h.Key, h.Value);
            if (request.Content is { } data)
            {
                clone.Content = new ByteArrayContent(await data.ReadAsByteArrayAsync(ct));
                foreach (var h in data.Headers) clone.Content.Headers.TryAddWithoutValidation(h.Key, h.Value);
            }
            var timer = System.Diagnostics.Stopwatch.StartNew();
            try
            {
                var response = await Public.SendAsync(clone, HttpCompletionOption.ResponseHeadersRead, ct);
                var type = response.Content.Headers.ContentType?.MediaType;
                if (type?.Contains("javascript") != true || !response.IsSuccessStatusCode)
                    Console.WriteLine($"{label} site {site} {request.Method} {(int)response.StatusCode} {type} {timer.ElapsedMilliseconds}ms");
                return response;
            }
            catch (Exception ex) when (SourceDiscovery.Recoverable(ex))
            {
                Console.WriteLine($"{label} site {site} {request.Method} {ex.GetType().Name} {timer.ElapsedMilliseconds}ms");
                throw;
            }
        }
    }

    public static async Task RunAsync(string root, CancellationToken ct = default)
    {
        foreach (var rejected in new[]
        {
            "file:///C:/invalid.mp4", "http://media.invalid/watch", "https://[::1]/private",
            "https://127.0.0.1/private", "https://192.168.1.1/private", "https://user@media.invalid/private"
        })
        {
            try { await WebMediaResolver.ResolveAsync(rejected, root, ct); }
            catch (InvalidDataException) { continue; }
            throw new InvalidOperationException("Expected an invalid playback URL to be rejected.");
        }

        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        try
        {
            await WebMediaResolver.SelfTestAsync(root, cancelled.Token);
            throw new InvalidOperationException("Expected cancellation.");
        }
        catch (OperationCanceledException) when (cancelled.IsCancellationRequested) { }

        await WebFixtures.Verify(root, ct);
        var result = await WebMediaResolver.SelfTestAsync(root, ct);
        if (result != "https://media.invalid/stream?part=2&q=hd")
            throw new InvalidOperationException("Failed to select the offline video source by MIME type.");
        Console.WriteLine("InPrivate WebView2: public media HTML, MIME, cancellation and URL validation passed.");
    }
}
