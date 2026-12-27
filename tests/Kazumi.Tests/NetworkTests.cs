using System.Net;
using System.Net.Sockets;
using System.Text;
using Kazumi.Core;

internal static class NetworkTests
{
    static void Check(bool value) { if (!value) throw new Exception("Public request or cache assertion failed"); }

    internal static async Task Run()
    {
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
            string privatePic = Path.Combine(art.FullName, "my-photo.img");
            foreach (string file in new[] { poster, search, date, privateFile, privatePic }) File.WriteAllText(file, "abcd");
            var inventory = CacheInventory.Read(folder.FullName);
            Check(inventory.Size() == (3, 12L) && inventory.Size(CacheArea.Catalog) == (1, 4L));
            File.AppendAllText(date, "new");
            Check(inventory.Clear(CacheArea.Search) == new CacheRemoval(1, 4, 0));
            Check(!File.Exists(search) && File.Exists(poster));
            Check(inventory.Clear(null) == new CacheRemoval(1, 4, 2));
            Check(!File.Exists(poster) && File.Exists(date) && File.Exists(privateFile) && File.Exists(privatePic));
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
