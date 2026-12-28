using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;
using System.Windows;
using System.Windows.Controls;

internal static class WebFixtures
{
    private const string Site = "https://video.example.test";
    private const string Embed = "https://embed.example.test:8443";
    private static readonly PlaybackHeaders Headers = new("KazumiRuleTest/1.0", Site + "/");

    internal static async Task Verify(string root, CancellationToken ct)
    {
        var server = new TestServer();
        using var client = new HttpClient(server);
        async Task<string> Resolve(string page, int height = 0) =>
            (await WebMediaResolver.ResolveCoreAsync(Site + page, root, client, Headers, height, ct)).Url;
        if (await Resolve("/static") != Site + "/show/hd.mp4" ||
            await Resolve("/static", 720) != Site + "/show/sd.mp4" ||
            await Resolve("/static", 240) != Site + "/show/sd.mp4" ||
            await Resolve("/adaptive", 720) != Site + "/adaptive.m3u8")
            throw new Exception("Static alternatives did not follow the quality preference.");
        foreach (var path in new[] { "/fake.m3u8", "/opaque", "/fake.mp4", "/private" })
        {
            try { await WebMediaResolver.DirectAsync(Site + path, ct, client, Headers); }
            catch (InvalidDataException) { continue; }
            throw new Exception("Accepted an invalid media response " + path);
        }
        if (await WebMediaResolver.DirectAsync(Site + "/transient", ct, client, Headers) != Site + "/transient" ||
            server.Attempts != 2) throw new Exception("Transient media failure was not retried once");
        if (await Resolve("/cold") != Site + "/cold.mp4" || server.ColdAttempts != 2)
            throw new Exception("The embedded media connection did not recover after a single connect timeout.");
        var failureTimer = System.Diagnostics.Stopwatch.StartNew();
        try { await Resolve("/lost"); throw new Exception("Failed media must not start playback."); }
        catch (HttpRequestException ex) when (ex.InnerException is TaskCanceledException) { }
        if (server.LostAttempts != 2 || failureTimer.Elapsed > TimeSpan.FromSeconds(9))
            throw new Exception("Repeated connect timeouts ignored the attempt or idle limit.");
        try { await WebMediaResolver.DirectAsync(Site + "/busy", ct, client, Headers); throw new Exception("Expected a service error."); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.ServiceUnavailable) { }
        if (server.BusyAttempts != 1) throw new Exception("Retried despite Retry-After.");
        Console.WriteLine("Media connection retry, idle failure and Retry-After passed.");
        if (await WebMediaResolver.DirectAsync(Site + "/signed", ct, client, Headers) != Site + "/signed")
            throw new Exception("Opaque playlist was not detected.");
        if (await Resolve("/desktop") != Site + "/show/hd.mp4")
            throw new Exception("Display scale shrank the desktop video viewport");
        if (await Resolve("/player") != Embed + "/stream?id=1" || !server.Posted ||
            await Resolve("/legacy") != Site + "/adaptive.m3u8" || server.Unexpected.Count != 0)
            throw new Exception("Frame, TLS-only redirect or anonymous transport failure: " + string.Join(", ", server.Unexpected));
        if (await Resolve("/retry-page") != Embed + "/stream?id=1")
            throw new Exception("A website fallback was cancelled on an intermediate error");
        var timer = System.Diagnostics.Stopwatch.StartNew();
        try { await Resolve("/rejected-page"); throw new Exception("A failed POST should not start playback"); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.BadGateway) { }
        if (server.Failures != 2 || timer.Elapsed > TimeSpan.FromSeconds(9))
            throw new Exception("Replayed an unsuccessful POST or held its slot too long");
        var post = await WebMediaResolver.ResolveCoreAsync(Site + "/post", root, client, Headers, 0, ct);
        if (post.Playlist == null || !Encoding.UTF8.GetString(post.Playlist).Contains(Embed + "/part.ts") ||
            !Encoding.UTF8.GetString(post.Playlist).Contains(Embed + "/header.mp4"))
            throw new Exception("POST-only playlist was reopened as GET or kept a relative URL");
        var master = ResolvedMedia.FromPlaylist(new Uri(Site + "/watch/stream"), Encoding.UTF8.GetBytes(
            "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=640x360\nsub/index.m3u8?x=1\n"));
        if (master.Playlist == null || !Encoding.UTF8.GetString(master.Playlist).Contains(Site + "/watch/sub/index.m3u8?x=1"))
            throw new Exception("Master playlist was resolved against the wrong base");
        foreach (string invalid in new[] { "file:///C:/private", "https://127.0.0.1/segment", "http://other.example.test/a",
            "#EXT-X-KEY:METHOD=AES-128,URI=\"ignored\"\na.ts", "#EXTVLCOPT:invalid-option\na.ts",
            "#EXT-X-MAP:URI=\"file:///C:/private\"\na.ts" })
        {
            try
            {
                ResolvedMedia.FromPlaylist(new Uri(Site + "/stream"), Encoding.UTF8.GetBytes(
                    "#EXTM3U\n#EXTINF:10,\n" + invalid + "\n#EXT-X-ENDLIST\n"));
                throw new Exception("An unsupported or private playlist was accepted");
            }
            catch (InvalidDataException) { }
        }
        using var cancel = CancellationTokenSource.CreateLinkedTokenSource(ct);
        var pending = WebMediaResolver.ResolveCoreAsync(Site + "/pending", root, client, Headers, 0, cancel.Token);
        await server.Opened.Task.WaitAsync(TimeSpan.FromSeconds(8), ct);
        cancel.Cancel();
        try { await pending; throw new Exception("In-flight WebView2 requests survived closure."); }
        catch (OperationCanceledException) when (cancel.IsCancellationRequested) { }
        await server.Closed.Task.WaitAsync(TimeSpan.FromSeconds(3), ct);
        if (server.WaitAttempts != 1) throw new Exception("Retried after closing the web player.");
        if (server.Unexpected.Count > 0) throw new Exception("A prohibited request escaped the sandbox");
        Console.WriteLine("Static quality, opaque HLS, false playlists, isolated iframe POST, redirect, credentials and pending cancellation passed.");
    }

    internal static async Task VerifyVisibleSearch(MainWindow owner)
    {
        var plain = RuleBookSamples.Template.Replace(".invalid", ".test");
        var json = plain.Replace("\"searchMode\"", """
            "antiCrawlerConfig":{"enabled":true,"captchaType":1,"captchaDetectType":2,"captchaDetectValue":"challenge-test"},
            "searchMode"
            """);
        var provider = new RuleClient(json);
        if (new RuleClient(plain).VerificationPage("test") != null ||
            new RuleClient(json.Replace("video.example.test/search?", "other.example.test/search?"))
                .VerificationPage("test") != null ||
            new RuleClient(json.Replace("\"captchaType\":1", "\"captchaType\":3")).VerificationPage("test") != null)
            throw new Exception("Verification must require a declared, same-site HTML challenge.");
        var page = provider.VerificationPage("test") ?? throw new Exception("Missing verification page");
        using (var scoped = provider.CreateVerificationClient())
        {
            try { await scoped.GetAsync("https://other.example.test/prohibited"); throw new Exception("Host scope missing"); }
            catch (HttpRequestException ex) when (ex.Message.Contains("仅允许公网")) { }
        }

        static IEnumerable<DependencyObject> Tree(DependencyObject view)
        {
            yield return view;
            for (int i = 0; i < System.Windows.Media.VisualTreeHelper.GetChildrenCount(view); i++)
                foreach (var node in Tree(System.Windows.Media.VisualTreeHelper.GetChild(view, i))) yield return node;
        }
        Button? Find(string title) => Tree(owner.Sheet).OfType<Button>().FirstOrDefault(b => b.IsVisible &&
            System.Windows.Automation.AutomationProperties.GetName(b) == title);
        static void Click(Button button) => button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        var service = new SearchSite();
        using var scopedSession = new HttpClient(service);
        List<MatchResult>? matches = null;
        owner.VerifySearch(provider, page, scopedSession, result => matches = result);
        await RouteSelectionSmoke.Until(() => service.Shown && Find("读取搜索结果")?.IsEnabled == true, "visible verification");
        Click(Find("读取搜索结果")!);
        await RouteSelectionSmoke.Until(() => matches?.Count == 2, "read search results with consent");
        Click(Find("关闭弹窗")!);
        if (owner.Shade.IsVisible || service.Forbidden || !service.Disposed || service.Searches != 2)
            throw new Exception("Unscoped challenge or abandoned session");
        owner.VerifySearch(provider, page, new HttpClient(new SearchSite()), _ => throw new Exception("Read after cancel"));
        Click(Find("关闭弹窗")!);
        await Task.Delay(240);
        if (owner.Shade.IsVisible) throw new Exception("Closing early reopened the dialog");
        Console.WriteLine("Visible search confirmation, origin isolation, no credential transfer and immediate close passed.");
    }

    internal static async Task MemoryPlaylist(string root)
    {
        string directory = Directory.CreateDirectory(Path.Combine(root, "hls-memory")).FullName;
        await Task.Run(() => HlsFixture.Generate(directory));
        await using var fixture = new HlsFixture(directory, holdBackup: false);
        fixture.ReleasePrimary();
        using var client = new HttpClient(new HttpClientHandler { UseProxy = false });
        string playlist = await client.GetStringAsync(fixture.Primary);
        string rewritten = string.Join('\n', playlist.Split('\n').Select(line =>
            line.StartsWith('#') || line.Trim().Length == 0 ? line : new Uri(fixture.Primary, line.Trim()).AbsoluteUri));
        var response = new ResolvedMedia("https://video.example.test/post", Encoding.UTF8.GetBytes(rewritten));
        using var engine = new LibVLC("--vout=dummy", "--no-audio", "--avcodec-hw=none");
        using var media = response.Open(engine);
        using var player = new MediaPlayer(engine);
        if (!player.Play(media)) throw new Exception("Memory playlist was rejected by the player");
        await RouteSelectionSmoke.Until(() => media.Statistics.DecodedVideo > 0 && player.Time > 0, "memory playlist");
        Console.WriteLine($"In-memory POST playlist decoded {media.Statistics.DecodedVideo} frames, {player.Length} ms.");
        player.Stop();
    }

    private sealed class SearchSite : HttpMessageHandler
    {
        internal bool Shown, Forbidden, Disposed;
        internal int Searches;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            if (request.RequestUri?.IdnHost != "video.example.test" || request.Method != HttpMethod.Get ||
                request.Headers.Contains("Cookie") || request.Headers.Authorization != null)
                Forbidden = true;
            if (request.RequestUri?.AbsolutePath != "/search") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
            Shown = true;
            var html = ++Searches == 1 ? """
                <html><body>本地网页会话测试
                <script>fetch('https://other.example.test/blocked').catch(() => {});</script>
                </body></html>
                """ : RuleBookSamples.Search;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new StringContent(html, Encoding.UTF8, "text/html") });
        }

        protected override void Dispose(bool disposing)
        {
            Disposed = true;
            base.Dispose(disposing);
        }
    }

    private sealed class TestServer : HttpMessageHandler
    {
        internal bool Posted;
        internal int Attempts, Failures, ColdAttempts, LostAttempts, BusyAttempts, WaitAttempts;
        internal readonly List<string> Unexpected = [];
        internal readonly TaskCompletionSource Opened = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal readonly TaskCompletionSource Closed = new(TaskCreationOptions.RunContinuationsAsynchronously);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var uri = request.RequestUri!;
            if (request.Headers.Contains("Cookie") || request.Headers.Authorization != null ||
                request.Headers.UserAgent.ToString() != Headers.UserAgent || request.Headers.Referrer?.AbsoluteUri != Headers.Referer)
                Unexpected.Add("unexpected headers");
            static HttpResponseMessage Body(string text, string type = "text/html") =>
                new(HttpStatusCode.OK) { Content = new StringContent(text, Encoding.UTF8, type) };
            static HttpResponseMessage Redirect(string target) =>
                new(HttpStatusCode.Redirect) { Headers = { Location = new Uri(target) } };
            switch (uri.AbsoluteUri)
            {
                case Site + "/transient": return ++Attempts == 1 ? new(HttpStatusCode.BadGateway) : Body("", "video/mp4");
                case Site + "/cold": return Body("""<script>fetch('/cold.mp4')</script>""");
                case Site + "/cold.mp4":
                    if (++ColdAttempts == 1) throw new TaskCanceledException("connect", new TimeoutException());
                    return Body("", "video/mp4");
                case Site + "/lost": return Body("""<script>fetch('/lost.mp4')</script>""");
                case Site + "/lost.mp4":
                    LostAttempts++;
                    throw new TaskCanceledException("connect", new TimeoutException());
                case Site + "/busy":
                    BusyAttempts++;
                    return new(HttpStatusCode.ServiceUnavailable)
                    {
                        Headers = { RetryAfter = new System.Net.Http.Headers.RetryConditionHeaderValue(TimeSpan.FromSeconds(10)) }
                    };
                case Site + "/desktop": return Body("""
                    <!doctype html><script>
                        fetch(innerWidth >= 1280 && innerHeight >= 720 ? '/show/hd.mp4' : '/show/sd.mp4');
                    </script>
                    """);
                case Site + "/static": return Body("""
                    <base href="/show/"><video>
                    <source src="sd.mp4" size="360"><source src="hd.mp4" label="1080p">
                    <source src="https://127.0.0.1/banned.mp4" size="2160"></video>
                    """);
                case Site + "/show/hd.mp4": case Site + "/show/sd.mp4": return Body("", "video/mp4");
                case Site + "/adaptive": return Body("""
                    <video><source src="sd.mp4" size="360"><source src="/adaptive.m3u8"></video>
                    """);
                case Site + "/adaptive.m3u8": case Site + "/signed": case Embed + "/stream?id=1":
                    return Body("\uFEFF \r\n#EXTM3U\n#EXTINF:1,\nx.ts\n", "application/octet-stream");
                case Site + "/fake.m3u8": return Body("<html>Error</html>", "application/vnd.apple.mpegurl");
                case Site + "/opaque": case Site + "/fake.mp4": return Body("No video here.", "application/octet-stream");
                case Site + "/private": return Redirect("https://127.0.0.1/blocked");
                case Site + "/player": return Body("""
                    <script>fetch('/blocked', {method:'POST', body:'no'});</script>
                    <iframe src="https://embed.example.test:8443/frame"></iframe>
                    """);
                case Embed + "/frame": return Body("""
                    <script>
                    (async () => {
                        await fetch('https://video.example.test/cross', {method:'POST', body:'no'}).catch(() => {});
                        await fetch('/large', {method:'POST', body:'z'.repeat(16385)}).catch(() => {});
                        const response = await fetch('/resolve', {method:'POST', headers: {'Content-Type':'application/json'}, body:'{"id":1}'});
                        if (response.ok) await fetch((await response.json()).src);
                    })();
                    </script>
                    """);
                case Embed + "/resolve":
                    Posted = request.Method == HttpMethod.Post && request.Content != null &&
                        await request.Content.ReadAsStringAsync(ct) == "{\"id\":1}";
                    return Body("""{"src":"/stream?id=1"}""", "application/json");
                case Site + "/retry-page": return Body("""<iframe src="https://embed.example.test:8443/backup"></iframe>""");
                case Site + "/rejected-page": return Body("""<iframe src="https://embed.example.test:8443/down"></iframe>""");
                case Embed + "/backup": return Body("""
                    <script>
                    fetch('/reject', {method:'POST',body:'test'}).then(r => {
                        if (r.status === 502) fetch('/stream?id=1');
                    });
                    </script>
                    """);
                case Embed + "/down": return Body("""<script>fetch('/reject', {method:'POST',body:'test'})</script>""");
                case Embed + "/reject" when request.Method == HttpMethod.Post:
                    Failures++;
                    return new(HttpStatusCode.BadGateway);
                case Site + "/post": return Body("""<iframe src="https://embed.example.test:8443/form"></iframe>""");
                case Embed + "/form": return Body("""<script>fetch('/playlist', {method:'POST',body:'id=1'});</script>""");
                case Embed + "/playlist" when request.Method == HttpMethod.Post:
                    return Body("#EXTM3U\n#EXT-X-MAP:URI=\"header.mp4\"\n#EXTINF:1,\npart.ts\n#EXT-X-ENDLIST\n", "application/vnd.apple.mpegurl");
                case Site + "/legacy": return Body("""<iframe src="https://embed.example.test:8443/legacy"></iframe>""");
                case Embed + "/legacy": return Body("""<script>fetch('/source')</script>""");
                case Embed + "/source": return Body("""{"url":"http://video.example.test/adaptive.m3u8"}""", "application/json");
                case Site + "/pending": return Body("""<script>fetch('/wait.mp4')</script>""");
                case Site + "/wait.mp4":
                    WaitAttempts++;
                    Opened.TrySetResult();
                    try { await Task.Delay(Timeout.Infinite, ct); }
                    finally { Closed.TrySetResult(); }
                    break;
            }
            Unexpected.Add(uri.AbsolutePath);
            return new(HttpStatusCode.BadRequest);
        }
    }
}
