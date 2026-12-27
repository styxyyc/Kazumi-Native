using System.Net;
using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

public static class DetailTests
{
    public static async Task Run()
    {
        Progress();
        await Credits();
        await Stills();
    }

    private static void Check(bool condition, string test)
    {
        if (!condition) throw new InvalidOperationException($"Details · {test}");
    }

    private static void Progress()
    {
        var library = new Library();
        var entry = new Entry(new(1, "公开作品", Episodes: 4)) { Status = WatchStatus.Wish };
        var first = new Episode(1, "一", "media.mp4", "media.ass") { ManualSubtitle = "local.srt", DanmakuOffset = 600 };
        entry.Items.Add(first);
        entry.Record(first, 40000, 100000, false);
        var previous = entry.Watched;
        Check(entry.MarkWatched(2, true) && entry.Find(2)?.Finished == true && entry.LastNumber == 2,
            "manual mark without source");
        Check(!entry.MarkWatched(2, true) && !entry.MarkWatched(0, true) && !entry.MarkWatched(100000, true),
            "reject repeated and invalid marks");
        Check(entry.MarkWatched(2, false) && entry.Find(2) == null && first.Position == 40000 &&
            entry.Watched == previous && entry.LastNumber == 1, "restore previous progress");
        Check(entry.MarkWatched(1, true) && first.Position == 100000 && entry.Status == WatchStatus.Watching,
            "use known duration");
        Check(entry.MarkWatched(1, false) && first.Resume == 0 && entry.Watched == null && entry.LastNumber == 0 &&
            first.Duration == 100000 && first.Source == "media.mp4" && first.ManualSubtitle == "local.srt" &&
            first.Subtitle == "media.ass" && first.DanmakuOffset == 600, "keep media and track preferences");
        var empty = new Entry(new(2, "无来源作品", Episodes: 4));
        empty.MarkWatched(1, true);
        library.Store(empty);
        Check(library.History.Single() == empty && empty.PreferredNumber(CatalogEpisode.DirectoryFor(empty, [])) == 2 &&
            empty.Items.Count == 1, "find next episode without materializing the directory");
        empty.MarkWatched(1, false);
        library.Store(empty);
        Check(!library.History.Any() && !library.Entries.Any(), "remove history-only row");
        Check(!new Entry(new(0, "样片")).MarkWatched(1, true), "sample exclusion");
    }

    private static async Task Credits()
    {
        string dir = Path.Combine(Path.GetTempPath(), "kazumi-credits-" + Guid.NewGuid().ToString("N"));
        try
        {
            var handler = new Response(request => request.RequestUri!.AbsolutePath switch
            {
                "/v0/subjects/31" => """
                    {"id":31,"type":2,"name":"A","rating":{"score":8,"rank":20,"total":130},
                     "infobox":[{"key":"制作","value":"委员会"},{"key":"动画制作","value":[{"v":"A社"},{"v":"B社"}]}]}
                    """,
                "/v0/subjects/31/characters" => """
                    [{"id":72,"name":"角色","relation":"主角","images":{"medium":"http://lain.bgm.tv/x.jpg"},
                      "actors":[{"name":"演员"},{"name":"演员"},{"name":"声优"}]},
                     {"id":3,"name":"配角","images":{"small":"file:///x"}}]
                    """,
                "/v0/subjects/31/persons" => """
                    [{"id":9,"name":"甲","relation":"监督"},{"id":9,"name":"甲","relation":"分镜"}]
                    """,
                "/v0/subjects/31/subjects" => """
                    [{"id":31,"type":2,"name":"A"},{"id":32,"type":2,"name":"B","name_cn":"续集","relation":"续集"},
                     {"id":32,"type":2,"name":"B"},{"id":33,"type":1,"name":"C"},{"id":34,"type":2,"name":"D","nsfw":true}]
                    """,
                _ => throw new InvalidOperationException("unexpected path")
            });
            using var client = new HttpClient(handler) { BaseAddress = new("https://catalog.invalid/") };
            var catalog = new Catalog(dir, client);
            var show = await catalog.DetailAsync(31);
            Check(show is { Rank: 20, Votes: 130, Studio: "A社、B社" }, "animation studio priority and votes");
            var cast = await catalog.CreditsAsync(31, false);
            Check(cast.Count == 2 && cast[0].Job == "配音 · 演员、声优" &&
                cast[0].Image == "https://lain.bgm.tv/x.jpg" && cast[1].Image == "", "voice credits and image host");
            Check((await catalog.CreditsAsync(31, true)).Single().Job == "监督、分镜", "merge staff roles");
            var related = (await catalog.RelatedAsync(31)).Single();
            Check(related.Show.Id == 32 && related.Relation == "续集", "filter related shows");
            await catalog.CreditsAsync(31, false);
            Check(handler.Calls == 4, "reuse catalogue cache");
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    private static async Task Stills()
    {
        var show = new Show(31, "流星！", Original: "Shooting Star", Date: "2024-02-19");
        var local = new Entry(show with { Title = "个人文件名" }) { Personal = new(-1, "个人文件名") };
        var clean = TmdbArtwork.PublicTitle(local);
        Check(clean.Title == "Shooting Star", "exclude renamed local title");
        const string search = """
            {"results":[
                {"id":314,"name":"shooting-star","genre_ids":[16],"first_air_date":"2024-04-01"},
                {"id":315,"name":"流星","genre_ids":[16],"first_air_date":"2020-04-01"},
                {"id":316,"name":"流星","genre_ids":[16],"first_air_date":"2024-04-01","adult":true},
                {"id":317,"name":"流星","genre_ids":[1],"first_air_date":"2024-04-01"}]}
            """;
        const string season = """
            {"season_number":1,"episodes":[
                {"episode_number":1,"still_path":"/a.jpg"},{"episode_number":2,"still_path":"/x_1.jpg"},
                {"episode_number":3,"still_path":"/../escape.png"},{"episode_number":4,"still_path":"https://site.invalid/x.jpg"},
                {"episode_number":5,"still_path":"//file.jpg"},{"episode_number":6,"still_path":"/file.png?q=1"}]}
            """;
        const string secret = "offline.fixture";
        var handler = new Response(request =>
        {
            var uri = request.RequestUri!;
            Check(uri.Scheme == "https" && uri.IdnHost == "api.themoviedb.org" && !uri.AbsoluteUri.Contains(secret) &&
                request.Headers.Authorization?.ToString() == "Bearer " + secret, "token scope");
            if (uri.AbsolutePath == "/3/search/tv")
                Check(uri.Query.Contains("query=Shooting%20Star") && uri.Query.Contains("first_air_date_year=2024"),
                    "search uses title and first airing year");
            return uri.AbsolutePath switch
            {
                "/3/authentication" => """{"success":true}""",
                "/3/search/tv" => search,
                "/3/tv/314/season/1" or "/3/tv/314/season/0" => season,
                _ => throw new InvalidOperationException("unexpected TMDB path")
            };
        });
        using var client = new HttpClient(handler);
        var tmdb = new TmdbArtwork(secret, client);
        Check(await tmdb.StillsAsync(new(-1, "个人文件名")) == null &&
            await tmdb.StillsAsync(new(31, "无年份")) == null && handler.Calls == 0, "no private or uncertain searches");
        await tmdb.VerifyAsync();
        var automatic = await tmdb.StillsAsync(clean);
        Check(automatic is { Source.Series: 314, Images.Count: 2 } && handler.Calls == 3, "unique season and valid images");
        var manual = await tmdb.StillsAsync(show, new(314, 1, 1));
        Check(manual?.Images.Single().Key == 1 && manual.Images[1] == "https://image.tmdb.org/t/p/w300/x_1.jpg" &&
            handler.Calls == 4, "positive offset skips search");
        var offset = await tmdb.StillsAsync(show, new(314, 1, -3));
        Check(offset?.Images.ContainsKey(4) == true, "negative offset");
        using var rows = JsonDocument.Parse(search.Replace("2020", "2024"));
        Check(TmdbArtwork.Match(show, rows.RootElement.GetProperty("results")) == null, "ambiguous title rejected");
        try { await tmdb.StillsAsync(show, new(314, 0)); throw new Exception("accepted wrong season"); }
        catch (JsonException) { }
        int before = handler.Calls;
        try { await tmdb.StillsAsync(show, new(314, 1, 6000)); throw new Exception("accepted invalid offset"); }
        catch (InvalidDataException) { }
        try { await tmdb.StillsAsync(show, null, new CancellationToken(true)); throw new Exception("ignored cancellation"); }
        catch (OperationCanceledException) { }
        Check(before == handler.Calls, "cancel before network");
        var library = new Library { TmdbLinks = { [31] = new(314, 1, -3) }, ShowEpisodeDescriptions = false };
        var json = JsonSerializer.Serialize(library);
        var restored = JsonSerializer.Deserialize<Library>(json)!;
        Check(!json.Contains(secret) && !json.Contains("image.tmdb.org") && !restored.TmdbEnabled &&
            !restored.ShowEpisodeDescriptions && restored.TmdbLinks[31].Offset == -3, "portable preferences only");
    }

    private sealed class Response(Func<HttpRequestMessage, string> body) : HttpMessageHandler
    {
        public int Calls { get; private set; }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            Calls++;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body(request)) });
        }
    }
}
