using System.Net;
using System.Text;
using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

internal static class DiscoveryTests
{
    private static void Check(bool ok, string why)
    {
        if (!ok) throw new InvalidOperationException("Discovery: " + why);
    }

    internal static async Task Run()
    {
        var layout = new HomeLayout { Order = [ShelfKind.Local, ShelfKind.Local, (ShelfKind)450], Hidden = [ShelfKind.Ranking] };
        layout.Normalize();
        Check(layout.Order.Count == 11 && layout.Visible.Count() == 10 && layout.Order[0] == ShelfKind.Local, "old layout");
        layout.Move(ShelfKind.Featured, 0);
        Check(layout.Order.Take(2).SequenceEqual([ShelfKind.Featured, ShelfKind.Local]), "move");
        Show[] chart = Enumerable.Range(1, 8).Select(n => new Show(n, "番剧" + n, Image: "https://example.org/1.png")).ToArray();
        var slides = layout.Spotlight(chart, [chart[2],chart[3]], [chart[2],chart[7]]);
        Check(slides.Count == 6 && slides.Select(s => s.Id).SequenceEqual([1,3,2,4,8,5]), "interleaving and de-duplication");
        layout.ChangeBatch();
        Check(layout.Spotlight(chart)[0].Id == 5 && layout.Preview(chart, new HashSet<int> {1,2,3}).Take(5).All(x => x.Id > 3), "batch");
        layout.Batch = int.MaxValue;
        layout.ChangeBatch();
        Check(layout.Batch == 0, "overflow");
        var library = new Library { Layout = layout };
        var work = library.Resolve(chart[0] with { Tags = ["动画","科幻","tv", "2026"], Studio = "studio" });
        library.CreateGroup("  例会  ");
        library.CreateGroup("待推荐");
        library.ToggleGroup(work,"例会");
        library.ToggleGroup(work,"待推荐");
        library.ChangeGroup("例会","周末");
        Check(library.Entries.Single() == work && work.Groups.SequenceEqual(["周末","待推荐"]), "multiple lists");
        library.ChangeGroup("待推荐",null);
        work.Status = WatchStatus.Watching;
        library.ChangeGroup("周末",null);
        Check(library.Entries.Single() == work && work.Groups.Count == 0, "unlink without losing entry");
        work.Favorite = true;
        var suggestions = library.SuggestedShows([work.Show, chart[2] with { Tags = ["动画", "2026"] },
            chart[1] with { Tags = ["科幻"] }, chart[3] with { Studio = "Studio" }]);
        Check(suggestions.Select(s => s.Show.Id).SequenceEqual([4,2]), "recommend locally");
        work.Items.Add(new Episode { Number = 5, Finished = true });
        var broadcasts = library.RecentBroadcasts(new Dictionary<int, List<CatalogEpisode>>
        {
            [1] = [new(1, "13", AirDate:"2026-01-02"), new(2,"14",AirDate:"2026-01-15"),
                new(5,"17",AirDate:"2026-01-16"),new(6,"18",AirDate:"2026-01-17"),new(7,"19",AirDate:"2026-02-30")]
        },new DateOnly(2026,1,16));
        Check(broadcasts.Single().Caption == "1月15日 · 第 14 集", "exclude future and finished");
        var date = new DateTime(2026,12,27,20,1,0);
        var reminder = new WeeklyReminder(23, "测试", 7, 20, 0) { Created = date.AddDays(-2) };
        Check(!reminder.Due(date.AddMinutes(-2)) && reminder.Due(date), "weekday and minute");
        reminder.LastShown = DateOnly.FromDateTime(date);
        Check(!reminder.Due(date.AddHours(1)) && !reminder.Due(date.AddDays(1)) && reminder.Due(date.AddDays(7)), "only once weekly");
        library.Reminders.Add(reminder);
        library.CreateGroup("收藏");
        library.ToggleGroup(work, "收藏");
        string root = Directory.CreateTempSubdirectory("KazumiDiscovery-").FullName;
        var store = new LibraryStore(root);
        store.Save(library);
        var restored = store.Load();
        Check(restored.Reminders.Single() == reminder && restored.Entries.Single().Groups.Single() == "收藏" &&
            restored.Layout.Hidden.Contains(ShelfKind.Ranking), "round trip");
        var handler = new Fixture();
        using var transport = new HttpClient(handler) { BaseAddress = new Uri("https://example.org") };
        var catalog = new Catalog(root, transport);
        var online = await catalog.RankingAsync();
        Check(online.Single().Title == "离线测试" && online[0] is { Rank: 45, Votes: 109 }, "online");
        var cache = Path.Combine(root, "bangumi", "ranking.json");
        await catalog.RankingAsync();
        Check(handler.Count == 1, "fresh cache");
        handler.Offline = true;
        using (catalog.RefreshScope()) await catalog.RankingAsync();
        Check(handler.Forced && handler.Count == 2 && catalog.IsStale("ranking"), "force and offline fallback");
        File.SetLastWriteTime(cache, DateTime.Today.AddSeconds(-1));
        await catalog.RankingAsync();
        Check(handler.Count == 3 && !handler.Forced, "expire at local midnight");
        handler.Offline = false;
        await catalog.RankingAsync();
        Check(handler.Count == 4 && !catalog.IsStale("ranking"), "recovery");
        File.Delete(cache);
        Directory.Delete(Path.Combine(root,"bangumi"));
        File.Delete(Path.Combine(root,"library.json"));
        Directory.Delete(root);
        Console.WriteLine("Home layout, chart rotation, recommendations, reminders, groups, stale catalog and refresh passed.");
    }

    private sealed class Fixture : HttpMessageHandler
    {
        public int Count;
        public bool Offline, Forced;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Count++;
            Forced = request.Headers.CacheControl?.NoCache == true;
            if (Offline) throw new HttpRequestException("fixture offline");
            const string body = """{"data":[{"id":99,"type":2,"name":"离线测试","rating":{"rank":45,"total":109}}]}""";
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                { Content = new StringContent(body, Encoding.UTF8, "application/json") });
        }
    }
}
