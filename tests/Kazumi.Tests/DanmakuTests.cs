using System.Net;
using System.Security.Cryptography;
using System.Text;
using Kazumi.Core;

internal static class DanmakuTests
{
    private static void Check(bool value, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!value) throw new InvalidOperationException($"Danmaku tests failed at line {line}.");
    }

    private static async Task Throws<T>(Func<Task> action) where T : Exception
    {
        try { await action(); }
        catch (T) { return; }
        throw new InvalidOperationException("Expected " + typeof(T).Name);
    }

    public static async Task Run()
    {
        const string xml = """
            <?xml version="1.0"?><i><d p="2,5,25,16777215,unused">顶</d><d p="1,1,18,255,unused">A &amp; B</d>
            <d p="2.5,4,25,0,unused">底</d><d p="NaN,1,25,0">无效</d><d p="3,7,25,0">脚本</d></i>
            """;
        const string json = """
            {"comments":[{"p":"1.125,1,1234,publisher-id","m":"测试"},{"p":"2,4,0","m":"底部"},
            {"p":"-1,1,255","m":"负数"},{"m":"缺少时间"},{"p":"2,1,255","m":"  "}]}
            """;
        var list = DanmakuFiles.Parse(Encoding.UTF8.GetBytes(xml));
        Check(list is [{ TimeMs: 1000, Color: 255, Text: "A & B", Mode: DanmakuMode.Scroll },
            { Mode: DanmakuMode.Top }, { Mode: DanmakuMode.Bottom, TimeMs: 2500 }]);
        var dandan = DanmakuFiles.Parse(Encoding.UTF8.GetBytes("\uFEFF" + json));
        Check(dandan is [{ TimeMs: 1125, Color: 1234 }, { Mode: DanmakuMode.Bottom }]);
        foreach (var text in new[] { "<!DOCTYPE i [<!ENTITY a 'test'>]><i><d p='1,1,20,0'>&a;</d></i>",
            "<i>", "[]", "invalid", """[{"p":"1e9999,1,2","m":"invalid"}]""" })
            await Throws<InvalidDataException>(() => Task.FromResult(DanmakuFiles.Parse(Encoding.UTF8.GetBytes(text))));
        await Throws<InvalidDataException>(() => Task.FromResult(DanmakuFiles.Parse(new byte[DanmakuFiles.MaxBytes + 1])));
        await Throws<InvalidDataException>(() => DanmakuFiles.ReadBoundedAsync(new MemoryStream(new byte[500]), 100, default));

        var style = new DanmakuPreferences { Rows = 3, TravelSeconds = 4 };
        var timeline = new DanmakuTimeline(list, style, 400, 3, _ => 60);
        Check(timeline.At(990).Count == 0);
        var frame = timeline.At(2000);
        Check(frame.Count == 2 && frame[0].Left(2000, 400, 4000) == 300 && frame[1].Left(2000, 400, 4000) == 170);
        Check(timeline.At(2000).Count == 2 && timeline.At(2700).Last().Lane == 2);
        Check(timeline.At(90000).Count == 0 && timeline.At(1100).Count == 1);
        style.BlockedWords = "abc，A & b";
        style.HideFixed = true;
        Check(new DanmakuTimeline(list, style, 400, 3, _ => 60).At(2600).Count == 0);
        var crowded = Enumerable.Range(0, 10000).Select(_ => list[0]).ToList();
        Check(new DanmakuTimeline(crowded, new(), 400, 3, _ => 60).At(1200).Count == 3);
        var dense = Enumerable.Range(0, 5000).Select(i => list[0] with { TimeMs = i }).ToList();
        Check(new DanmakuTimeline(dense, new() { Rows = 18 }, 5000, 18, _ => 2).At(4000).Count <= 96);
        Check(new Episode { DanmakuOffset = 999999 }.DanmakuOffset == 120000);

        var folder = Directory.CreateTempSubdirectory("KazumiDanmaku");
        var storage = new DanmakuFiles(folder.FullName);
        try
        {
            var key = await storage.SaveAsync(dandan);
            var disk = await File.ReadAllTextAsync(Path.Combine(folder.FullName, "danmaku", key + ".json"));
            Check(!disk.Contains("publisher-id") && (await storage.RestoreAsync(key)).SequenceEqual(dandan));
            var library = new Library { Danmaku = style };
            var entry = library.Create("示例");
            entry.Items = [new Episode(1, "第一集", "one.mp4") { DanmakuCache = key, DanmakuOffset = 500 },
                new Episode(2, "第二集", "two.mp4")];
            library.Store(entry);
            var store = new LibraryStore(folder.FullName);
            store.Save(library);
            var restored = store.Load();
            Check(restored.Danmaku.HideFixed && restored.Entries.Single().Items is
                [{ DanmakuOffset: 500, DanmakuCache: not null }, { DanmakuCache: null }]);
            await Throws<InvalidDataException>(() => storage.RestoreAsync("../relative"));
            storage.Remove(key);
            Check(!folder.GetFiles(key + ".json", SearchOption.AllDirectories).Any());
        }
        finally { folder.Delete(recursive: true); }

        using var handler = new Mock();
        using var http = new HttpClient(handler);
        var client = new DanmakuClient("fixture", "test-secret", http);
        await Throws<InvalidDataException>(() => DanmakuFiles.ImportUrlAsync("https://127.0.0.1/test", http, default));
        await Throws<InvalidDataException>(() => DanmakuFiles.ImportUrlAsync("http://example.test/test", http, default));
        await Throws<InvalidDataException>(() => client.SearchAsync("x", default));
        await Throws<OperationCanceledException>(() => client.SearchAsync("名字", new CancellationToken(true)));
        Check(handler.Calls == 0);
        handler.Body = """{"seasons":[]}""";
        await client.VerifyAsync(default);
        handler.Body = """{"animes":[{"animeId":5,"animeTitle":"动画"},{"animeId":5,"animeTitle":"重复"}]}""";
        Check(await client.SearchAsync("风 & 雨", default) is [{ Id: 5, Title: "动画" }]);
        Check(handler.Query.Contains("anime=%E9%A3%8E%20%26%20%E9%9B%A8"));
        handler.Body = """{"bangumi":{"animeId":5,"episodes":[{"episodeId":987,"episodeTitle":"首集","episodeNumber":1}]}}""";
        var episodes = await client.EpisodesAsync(5, default);
        var choice = DanmakuEpisode.Suggest(episodes, 1);
        Check(choice?.Id == 987 && DanmakuEpisode.Suggest([choice, choice], 1) == null);
        handler.Body = json;
        Check((await client.CommentsAsync(choice!.Id, default)).SequenceEqual(dandan));
        Check(handler.Path == "/api/v2/comment/987");
        handler.Body = """{"success":false,"errorCode":12,"message":"private"}""";
        await Throws<InvalidDataException>(() => client.VerifyAsync(default));
        handler.Code = HttpStatusCode.Forbidden;
        await Throws<InvalidDataException>(() => client.VerifyAsync(default));
        handler.Code = HttpStatusCode.OK;
        handler.Body = xml;
        Check((await DanmakuFiles.ImportUrlAsync("https://example.test/list", http, default)).SequenceEqual(list));
        Console.WriteLine("Danmaku parsing, lanes, seek, preferences, cache, service and privacy checks passed.");
    }

    private sealed class Mock : HttpMessageHandler
    {
        public int Calls;
        public string Body = "", Path = "", Query = "";
        public HttpStatusCode Code = HttpStatusCode.OK;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Calls++;
            var uri = request.RequestUri!;
            Path = uri.AbsolutePath;
            Query = uri.Query;
            Check(request.Method == HttpMethod.Get && uri.Scheme == "https" && !uri.AbsoluteUri.Contains("test-secret"));
            if (uri.IdnHost == "api.dandanplay.net")
            {
                Check(request.Headers.GetValues("X-AppId").Single() == "fixture");
                var ts = request.Headers.GetValues("X-Timestamp").Single();
                var bytes = Encoding.UTF8.GetBytes("fixture" + ts + Path + "test-secret");
                Check(request.Headers.GetValues("X-Signature").Single() == Convert.ToBase64String(SHA256.HashData(bytes)));
            }
            else Check(uri.IdnHost == "example.test" && !request.Headers.Contains("X-Signature"));
            return Task.FromResult(new HttpResponseMessage(Code) { Content = new StringContent(Body) });
        }
    }
}
