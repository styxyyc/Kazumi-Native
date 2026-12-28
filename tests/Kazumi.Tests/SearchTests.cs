using System.Net;
using System.Text.Json;
using Kazumi.Core;

internal static class SearchTests
{
    private static void Check(bool result, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!result) throw new Exception($"Search test failed on line {line}");
    }

    public static async Task Run()
    {
        var titles = Catalog.ExtractTitles("""
            {"items":[
              {"title":"けいおん！","titleTranslate":{"zh-Hans":["轻音少女"],"en":["K-ON!"]},"type":"tv","begin":"2009-04-03T00:00Z","sites":[{"site":"bangumi","id":"1424"},{"site":"extra","url":"https://untrusted.invalid/"}]},
              {"title":"duplicate","type":"tv","sites":[{"site":"bangumi","id":"1424"}]},
              {"title":"invalid","type":"tv","sites":[{"site":"bangumi","id":"./123"}]},
              {"title":"hidden","type":"movie","nsfw":true,"sites":[{"site":"bangumi","id":"8"}]},
              {"title":"轻音少女 第二季","type":"tv","begin":"2010-04-07","sites":[{"site":"bangumi","id":"9"}]}]}
            """u8.ToArray(), default);
        Check(titles.Count == 2 && !JsonSerializer.Serialize(titles).Contains("untrusted"));
        var first = Catalog.MatchTitles(titles,"轻 音少女",null,0,1,default);
        Check(first.Items is [{ Id:1424 }] && first.Next == 1 && first.Limited && first.CacheKey == Catalog.LocalTitlesKey);
        Check(Catalog.MatchTitles(titles,"轻音少女",null,1,1,default).Items is [{ Id:9 }]);
        Check(Catalog.MatchTitles(titles,"ＫＯＮ",2009,0,1,default).Items is [{ Title:"轻音少女" }]);
        Check(Catalog.MatchTitles(titles,"轻音",2010,0,1,default).Items is [{ Id:9 }]);
        Check(Catalog.MatchTitles(titles,"！",null,0,1,default).Items.Count==0);
        var library = new Library();
        for (int i = 0; i < 15; i++) library.RememberSearch("Test " + i);
        library.RememberSearch(" test 4 ");
        Check(library.RecentSearches.Count == 12 && library.RecentSearches[0] == "test 4" &&
            !library.RecentSearches.Contains("Test 4"));

        var a = new Entry(new Show(42, "风之旅", "Original", Rating: 8.1, Date: "2024-04-01",
            Tags: ["奇幻"], Rank: 2, Votes: 100)) { Groups = ["春季"] };
        var b = new Entry(new Show(-20, "本地作品", Rating: 8.2, Date: "2024-09-05", Votes: 200))
            { Items = [new Episode(1, "一", "private-name.mp4")] };
        var local = new[] { a, b };
        Check(HomeLayout.TopRated([a.Show, new Show(30,"过少", Rating:10,Votes:1)],
            [a.Show, new Show(80,"乙", Rating:8.5, Votes:140)]) is [{Id:80},{Id:42}]);
        Check(new SearchFilters("original", "奇幻", 2024, Group: "春季").MatchLocal(local).Single() == a);
        Check(new SearchFilters("PRIVATE-NAME").MatchLocal(local).Single() == b);
        Check(new SearchFilters(Order: SearchOrder.Score).MatchLocal(local).First() == b);
        Check(new SearchFilters(Order: SearchOrder.Rank).MatchLocal(local).First() == a);
        Check(new SearchFilters("春季").MatchLocal(local).Single() == a);
        Check(new SearchFilters(Year: 2025).MatchLocal(local).Count == 0);

        var temporary = Directory.CreateTempSubdirectory("Kazumi-Search-");
        try
        {
            var mock = new Mock();
            using var http = new HttpClient(mock) { BaseAddress = new Uri("https://example.test") };
            var catalog = new Catalog(temporary.FullName, http);
            var query = new SearchFilters("晴天", "奇幻", 2024, SearchOrder.Score);
            var page = await catalog.SearchPageAsync(query, 0, 4);
            Check(page.Next == 4 && page.Items is [{ Id: 42 }]);
            using var sent = JsonDocument.Parse(mock.LastBody);
            var body = sent.RootElement;
            Check(body.GetProperty("keyword").GetString() == "晴天" && body.GetProperty("sort").GetString() == "score");
            var filter = body.GetProperty("filter");
            Check(filter.GetProperty("tag")[0].GetString() == "奇幻" && !filter.GetProperty("nsfw").GetBoolean() &&
                filter.GetProperty("air_date")[0].GetString() == ">=2024-01-01" &&
                filter.GetProperty("air_date")[1].GetString() == "<2025-01-01");
            Check((await catalog.SearchPageAsync(query, 4, 4)).Next == null);
            Check((await catalog.SearchPageAsync(query, 0, 4)).Items.Count == 1 && mock.Count == 2);
            var strange = await catalog.SearchPageAsync(new("*../?"), 0, 4);
            var directory = Path.Combine(temporary.FullName, "bangumi");
            File.WriteAllText(Path.Combine(directory, "search-unrelated.json"), "{}");
            Check(catalog.ClearSearchCache("*../?") == 1 && File.Exists(Path.Combine(directory, page.CacheKey + ".json")));
            Check(catalog.ClearSearchCache() == 2 && File.Exists(Path.Combine(directory, "search-unrelated.json")));
            Check(!File.Exists(Path.Combine(directory, strange.CacheKey + ".json")));

            mock.QuarterFails = true;
            var limited = await catalog.SeasonAsync(2024, 2);
            Check(limited.Limited && limited.Items is [{ Id: 42 }] && mock.Months == 3);
            Check(Catalog.SeasonMatches([a.Show, b.Show, a.Show], new DateOnly(2024, 4, 1)) is [{ Id: 42 }]);
            mock.QuarterFails = false;
            var full = await catalog.SeasonAsync(2024, 4);
            Check(!full.Limited && mock.LastBody.Contains("2025-01-01"));

            int before = mock.Count;
            try
            {
                await catalog.SearchPageAsync(query, ct: new CancellationToken(true));
                throw new InvalidOperationException("Canceled search reached HTTP");
            }
            catch (OperationCanceledException) { }
            Check(mock.Count == before);

            byte[] image = [0xff, 0xd8, 0xff, 0x11, 0xff, 0xd9];
            var matches = await SearchScene.IdentifyAsync(image, http, default);
            Check(matches is [{ Id: 7, Title: "风之旅", Seconds: 4, Episode: "第 3–4 集", Score: .93 }]);
            Check(mock.TraceCalls == 1 && mock.Jpeg!.SequenceEqual(image));
            try
            {
                await SearchScene.IdentifyAsync([1, 2, 3], http, default);
                throw new Exception("Not a JPEG");
            }
            catch (InvalidDataException) { }
            Check(mock.TraceCalls == 1);
        }
        finally { temporary.Delete(recursive: true); }
        Console.WriteLine("Search filters, pages, local history, targeted cache cleanup, seasonal fallback and mock scene lookup passed.");
    }

    private sealed class Mock : HttpMessageHandler
    {
        public string LastBody = "";
        public int Count, Months, TraceCalls;
        public bool QuarterFails;
        public byte[]? Jpeg;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Interlocked.Increment(ref Count);
            var uri = request.RequestUri!;
            if (uri.Host == "api.trace.moe")
            {
                Check(request.Method == HttpMethod.Post && request.Headers.CacheControl?.NoStore == true &&
                    request.Content?.Headers.ContentType?.MediaType == "image/jpeg" && uri.Query == "?anilistInfo&cutBorders=1");
                Jpeg = await request.Content!.ReadAsByteArrayAsync(ct);
                TraceCalls++;
                return Json("""
                    {"result":[{"anilist":{"id":7,"isAdult":false,"title":{"native":"旧候选"}},"similarity":0.4},
                    {"anilist":{"id":7,"isAdult":false,"title":{"native":"风之旅"}},"similarity":0.93,"episode":[3,4],"from":4.1},
                    {"anilist":{"id":8,"isAdult":true,"title":{"native":"过滤"}},"similarity":0.98},
                    {"anilist":{"id":9,"title":{"native":"未知"}},"similarity":0.99}]}
                    """);
            }
            Check(uri.Host == "example.test");
            if (uri.AbsolutePath == "/v0/subjects")
            {
                Interlocked.Increment(ref Months);
                return Json("""
                    {"data":[{"id":42,"type":2,"name":"春","date":"2024-04-01"},
                    {"id":11,"type":2,"name":"夏","date":"2024-07-01"}]}
                    """);
            }
            Check(request.Method == HttpMethod.Post && uri.AbsolutePath == "/v0/search/subjects");
            if (QuarterFails) return new(HttpStatusCode.BadGateway);
            LastBody = await request.Content!.ReadAsStringAsync(ct);
            return Json("""
                {"total":7,"data":[{"id":42,"type":2,"name":"风之旅"},{"id":42,"type":2,"name":"同一条"},
                {"id":1,"type":3,"name":"其他分类"},{"id":2,"type":2,"nsfw":true,"name":"成人"}]}
                """);
        }

        private static HttpResponseMessage Json(string text) => new(HttpStatusCode.OK) { Content = new StringContent(text) };
    }
}
