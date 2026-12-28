using System.Net;
using System.Net.Sockets;
using System.Text;
using Kazumi.Core;

internal static class NetworkTests
{
    static void Check(bool value) { if (!value) throw new Exception("Public request or cache assertion failed"); }

    private static async Task PublicRaces()
    {
        var stopped = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var winner = await PublicRead.FirstValidAsync(2, 20, 2000, async (i, token) =>
        {
            if (i == 1) return "image";
            try { await Task.Delay(Timeout.Infinite, token); }
            finally { stopped.TrySetResult(); }
            throw new Exception("Unexpected completion");
        }, default);
        Check(winner == (1, "image"));
        await stopped.Task.WaitAsync(TimeSpan.FromSeconds(1));
        int calls = 0;
        var first = await PublicRead.FirstValidAsync(2, 100, 1000, (i, _) => Task.FromResult(++calls), default);
        Check(first == (0, 1) && calls == 1);
        var third = await PublicRead.FirstValidAsync(3, 10, 600, async (i, token) =>
        {
            if (i != 2) await Task.Delay(Timeout.Infinite, token);
            return i;
        }, default);
        Check(third.Index == 2);
        using var cancel = new CancellationTokenSource();
        cancel.Cancel();
        try { await PublicRead.FirstValidAsync(2, 10, 100, (i, _) => Task.FromResult(++calls), cancel.Token); }
        catch (OperationCanceledException) { Check(calls == 1); return; }
        throw new Exception("取消后仍然发送请求");
    }

    internal static async Task Run()
    {
        await PublicRaces();
        foreach (var text in new[] { "https://host", "name@host", "host:8080", @"host\path", "", "127.1", "x#x", "name?x=5", "0.0.0.0" })
        {
            try { new CatalogProxy(ProxyKind.Http, text, 1080).Endpoint(); throw new Exception("proxy input accepted"); }
            catch (InvalidDataException) { }
        }
        Check(new CatalogProxy(ProxyKind.Socks5, "[::1]", 1080).Endpoint().Port == 1080);
        var cover = new Uri("https://lain.bgm.tv/pic/cover/l/12/1234_ABC.jpg");
        Check(CatalogNetwork.ArtCandidates(cover, ImageRoute.Direct).Length == 1);
        Check(CatalogNetwork.ArtCandidates(cover, ImageRoute.RelayFirst)[0].Host == "wsrv.nl");
        Check(CatalogNetwork.ArtCandidates(cover, ImageRoute.Automatic)[0] == cover);
        foreach (var uri in new[] { cover + "?auth=abc", cover + "#x", "https://example.org/pic/cover/test.jpg",
            "https://user@lain.bgm.tv/pic/cover/test.jpg", "https://lain.bgm.tv/profile.png",
            "https://lain.bgm.tv/pic/cover/../cover/x.jpg" })
            Check(CatalogNetwork.ArtCandidates(new Uri(uri), ImageRoute.RelayFirst).Length == 1);

        foreach (var uri in new[] {
            "https://lain.bgm.tv/r/400/pic/crt/l/ab/cd/42_abc.jpg?r=1234",
            "https://lain.bangumi.tv/r/100x100/pic/cover/l/12/34/42_X.jpg",
            "https://api.bgm.tv/v0/characters/42/image?type=medium",
            "https://api.bgm.tv/v0/persons/123/image?type=grid",
            "https://api.bgm.tv/v0/subjects/42/image?type=large" })
        {
            var alt = CatalogNetwork.ArtCandidates(new Uri(uri), ImageRoute.RelayFirst);
            Check(alt.Length == 2 && alt[0].Host == "wsrv.nl" && !alt[0].Query.Contains("1234"));
            Check(!uri.Contains("?type=") || Uri.UnescapeDataString(alt[0].Query).EndsWith(uri.Split('?')[1]));
        }
        foreach (var uri in new[] { cover + "?r=2&private=3", "https://api.bgm.tv/v0/subjects/42/image?type=big",
            "https://api.bgm.tv/v0/subjects/42/image?type=large&token=x", "https://api.bgm.tv/v0/users/1/image?type=large",
            "https://api.bgm.tv:8000/v0/characters/7/image?type=grid", "https://lain.bgm.tv/pic/crt/l/4%32.jpg" })
            Check(!CatalogNetwork.IsPublicPicture(new Uri(uri)));
        Check(CatalogNetwork.CoverThumbnail(cover)?.AbsolutePath == "/r/400/pic/cover/l/12/1234_ABC.jpg");
        Check(CatalogNetwork.CoverThumbnail(new Uri(cover+"?private=1")) == null);
        Check(CatalogNetwork.CoverThumbnail(new Uri("https://api.bgm.tv/v0/subjects/1424/image?type=large"))?.Query == "?type=common");
        Check(CatalogNetwork.CoverThumbnail(new Uri("https://api.bgm.tv/v0/characters/42/image?type=large")) == null);
        var before = new Library { Images = ImageRoute.Direct };
        before.ApplyNetwork();
        Check(before.Images == ImageRoute.Automatic && CatalogNetwork.Automatic);
        CatalogNetwork.ArtworkSucceeded(true);
        Check(CatalogNetwork.ArtCandidates(cover, ImageRoute.Automatic)[0].Host == "wsrv.nl");
        before.Images = ImageRoute.Direct;
        before.PublicFallback = false;
        before.ApplyNetwork();
        Check(!CatalogNetwork.Automatic && CatalogNetwork.Images == ImageRoute.Direct &&
            CatalogNetwork.ArtCandidates(cover, ImageRoute.Automatic)[0] == cover);
        new Library { Images = ImageRoute.Direct, PublicProxy = new(ProxyKind.Http,"localhost",3128) }.ApplyNetwork();
        Check(!CatalogNetwork.Automatic && CatalogNetwork.Images == ImageRoute.Direct);
        CatalogNetwork.Configure(null,ImageRoute.Automatic);
        new Library { DirectPublicHttp = true }.ApplyNetwork();
        Check(CatalogNetwork.DirectPublicHttp && CatalogNetwork.Automatic);
        CatalogNetwork.RuleRoutes.Remember(2);
        CatalogNetwork.ArtworkSucceeded(true);
        CatalogNetwork.ResetRoutePreferences();
        Check(CatalogNetwork.RuleRoutes.Preferred == 0 && CatalogNetwork.ArtCandidates(cover, ImageRoute.Automatic)[0] == cover);
        new Library { DirectPublicHttp = true, PublicProxy = new(ProxyKind.Http,"localhost",3128) }.ApplyNetwork();
        Check(!CatalogNetwork.DirectPublicHttp && !CatalogNetwork.Automatic);
        CatalogNetwork.Configure(null,ImageRoute.Automatic);
        PublicEndpoints();

        using var pin = new HttpRequestMessage(HttpMethod.Get, "https://media.example.org/search?q=cat");
        var initial = pin.RequestUri!;
        try { CatalogNetwork.PinRule(pin, initial, [IPAddress.Parse("8.8.8.8"), IPAddress.Loopback]); throw new Exception("mixed IPs"); }
        catch (HttpRequestException) { }
        CatalogNetwork.PinRule(pin, initial, [IPAddress.Parse("8.8.8.8")]);
        Check(pin.Headers.Host == "media.example.org" && pin.RequestUri!.Host == "8.8.8.8" && pin.RequestUri.PathAndQuery == "/search?q=cat");

        using var normal = new HttpClient(new FailIfCalled());
        try
        {
            CatalogNetwork.Configure(new(ProxyKind.Http, "bad/host", 80), ImageRoute.Direct);
            using var blocked = new HttpRequestMessage(HttpMethod.Get, cover);
            try { await CatalogNetwork.SendAsync(normal, blocked, PublicRequest.Artwork, default); throw new Exception("proxy failed open"); }
            catch (HttpRequestException) { }
            CatalogNetwork.Configure(new(ProxyKind.Http, "127.0.0.1", 18888), ImageRoute.Direct);
            using var auth = new HttpRequestMessage(HttpMethod.Get, cover);
            auth.Headers.Authorization = new("Bearer", "test");
            try { await CatalogNetwork.SendAsync(normal, auth, PublicRequest.Catalog, default); throw new Exception("account leak"); }
            catch (HttpRequestException e) { Check(e.Message.Contains("账号")); }
        }
        finally { CatalogNetwork.Configure(null, ImageRoute.Direct); }
        foreach (var kind in Enum.GetValues<ProxyKind>()) await ProbeProtocol(kind);
        CheckCache();
        Console.WriteLine("Public proxy protocols, DNS guard, cover relay boundaries and cache ownership passed.");
    }

    private static void PublicEndpoints()
    {
        static string? Lookup(string path)
        {
            using var request = new HttpRequestMessage(HttpMethod.Get,path);
            return Catalog.PublicMirror("test",request)?.AbsolutePath;
        }
        Check(Lookup("calendar") == "/p1/calendar" && Lookup("v0/subjects/42") == "/p1/subjects/42" &&
              Lookup("v0/subjects/42/characters") == "/v0/subjects/42/characters" &&
              Lookup("v0/episodes?subject_id=42&type=0&limit=100&offset=100") == "/v0/episodes");
        foreach (var path in new[] { "https://api.bgm.tv/calendar","calendar?auth=test", "v0/subjects/42#token",
            "v0/subjects/1/persons?user=1","v0/subjects/0","v0/me","v0/episodes?subject_id=42&type=0&limit=100&offset=0&x=1" })
            Check(Lookup(path) == null);
        using var post = Catalog.FilteredRequest("never-send",null, SearchOrder.Match,null,null,0,24);
        Check(Catalog.PublicMirror("search-hash",post) == null);
        Check(Catalog.PublicMirror("season-2026-4",post)?.AbsoluteUri ==
            "https://api.kazumi.fyi/kazumi/v1/calendar/season?start=2026-10-01&end=2027-01-01");
        Check(Catalog.PublicMirror("popular",post)?.AbsoluteUri == "https://api.kazumi.fyi/kazumi/v1/popular/subjects");
        post.Headers.Add("Cookie","id=123");
        Check(Catalog.PublicMirror("popular",post) == null);
    }

    private sealed class FailIfCalled : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => throw new Exception("Unexpected fallback");
    }

    // This loopback listener never opens an outbound connection. Verify the initial protocol bytes, then decline.
    private static async Task ProbeProtocol(ProxyKind kind)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        var ct = timeout.Token;
        using var proxy = new TcpListener(IPAddress.Loopback, 0);
        proxy.Start();
        var endpoint = new CatalogProxy(kind, "127.0.0.1", ((IPEndPoint)proxy.LocalEndpoint).Port);
        var probe = CatalogNetwork.ProbeAsync(endpoint, ct);
        using (var socket = await proxy.AcceptTcpClientAsync(ct))
        {
            var stream = socket.GetStream();
            if (kind == ProxyKind.Http)
            {
                using var reader = new StreamReader(stream, Encoding.ASCII, leaveOpen: true);
                Check(await reader.ReadLineAsync(ct) == "CONNECT api.bgm.tv:443 HTTP/1.1");
                await stream.WriteAsync("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"u8.ToArray(), ct);
            }
            else
            {
                var hello = new byte[3];
                await stream.ReadExactlyAsync(hello, ct);
                if (kind == ProxyKind.Https) Check(hello[0] == 0x16 && hello[1] == 3);
                else { Check(hello.SequenceEqual(new byte[] { 5, 1, 0 })); await stream.WriteAsync(new byte[] { 5, 255 }, ct); }
            }
        }
        proxy.Stop();
        try { await probe; throw new Exception("Proxy fallback after refusal"); }
        catch (HttpRequestException) { }
    }

    private static void CheckCache()
    {
        DirectoryInfo folder = Directory.CreateTempSubdirectory("KazumiCacheTest-");
        var art = folder.CreateSubdirectory("artwork");
        var catalog = folder.CreateSubdirectory("bangumi");
        try
        {
            string poster = Path.Combine(art.FullName, new string('A', 64) + ".img");
            string search = Path.Combine(catalog.FullName, "search-" + new string('C', 64) + ".json");
            string date = Path.Combine(catalog.FullName, "calendar.json");
            string privateFile = Path.Combine(catalog.FullName, "my-notes.json");
            string titles = Path.Combine(catalog.FullName, Catalog.LocalTitlesKey + ".json");
            string privatePic = Path.Combine(art.FullName, "my-photo.img");
            foreach (string file in new[] { poster, search, date, privateFile, privatePic, titles }) File.WriteAllText(file, "abcd");
            var inventory = CacheInventory.Read(folder.FullName);
            Check(inventory.Size() == (4, 16L) && inventory.Size(CacheArea.Catalog) == (2, 8L));
            File.AppendAllText(date, "new");
            Check(inventory.Clear(CacheArea.Search) == new CacheRemoval(1, 4, 0));
            Check(!File.Exists(search) && File.Exists(poster));
            Check(inventory.Clear(null) == new CacheRemoval(2, 8, 2));
            Check(!File.Exists(poster) && !File.Exists(titles) && File.Exists(date) && File.Exists(privateFile) && File.Exists(privatePic));
        }
        finally
        {
            foreach (var dir in new[] { art, catalog })
            {
                foreach (var file in dir.GetFiles()) file.Delete();
                dir.Delete();
            }
            folder.Delete();
        }
    }
}
