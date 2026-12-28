using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private List<Show> season = [], ranking = [];
    private readonly Dictionary<int, List<CatalogEpisode>> recentDirectories = [];
    private readonly Dictionary<string, string> homeIssues = [];
    private bool localRanking;
    private DateTime lastBatch, lastDay;
    private static string ShelfTitle(ShelfKind shelf) => shelf switch
    {
        ShelfKind.Featured => "精选推荐", ShelfKind.Continue => "继续观看", ShelfKind.Recent => "追番新集",
        ShelfKind.Today => "今日放送", ShelfKind.Following => "我的追番", ShelfKind.Season => "当季新番",
        ShelfKind.Recommended => "根据喜爱推荐", ShelfKind.Local => "本地媒体", ShelfKind.Popular => "人气番剧",
        ShelfKind.Favorites => "我的喜爱", ShelfKind.Ranking => "高分佳作", _ => ""
    };

    private void BeginDiscovery()
    {
        lastDay = DateTime.Today;
        lastBatch = DateTime.Now;
        if (library.Layout.Batch > 0) library.Layout.ChangeBatch();
        else library.Layout.Batch = 1;
        Save();
        Activated += (_, _) =>
        {
            if (!ready || shuttingDown || DateTime.Now - lastBatch < TimeSpan.FromMinutes(30) && lastDay == DateTime.Today) return;
            if (lastDay != DateTime.Today)
            {
                lastDay = DateTime.Today;
                day = Today;
                if (library.Online && details == null) FetchHome();
            }
            RotateBatch();
            if (details == null && place == Place.Home) Refresh();
        };
    }

    private void RotateBatch()
    {
        lastBatch = DateTime.Now;
        library.Layout.ChangeBatch();
        feature = 0;
        offsetsByShelf.Clear();
        Save();
    }

    private void RefreshCatalog()
    {
        if (!library.Online) { Notify("在线番剧资料已关闭"); return; }
        using var force = catalog.RefreshScope();
        if (details != null)
        {
            ResetDetail();
            Refresh();
            Enrich(details);
        }
        else if (place == Place.Search)
        {
            resultKey = "";
            Refresh();
        }
        else
        {
            FetchHome();
            Refresh();
        }
    }

    private void FetchHome() => FetchHome(null);

    private async void FetchHome(string? only)
    {
        if (!library.Online || shuttingDown) return;
        network.Cancel();
        network.Dispose();
        network = new();
        var token = network.Token;
        busy = true;
        var visible = library.Layout.Visible.ToHashSet();
        bool suggested = visible.Contains(ShelfKind.Recommended) && library.Entries.Any(e => e.Favorite);
        bool spotlight = visible.Contains(ShelfKind.Featured);
        int quarter = (DateTime.Today.Month - 1) / 3 + 1;
        int year = DateTime.Today.Year;
        List<Task> jobs = [];
        bool rankingFailed = false;
        if (only == null) homeIssues.Clear();
        else homeIssues.Remove(only);

        Add("popular", visible.Contains(ShelfKind.Popular) || suggested || spotlight || place is Place.Popular or Place.Search, async () =>
        {
            var value = await catalog.PopularAsync(token);
            token.ThrowIfCancellationRequested();
            popular = value;
            return catalog.IsStale("popular");
        });
        Add("calendar", visible.Contains(ShelfKind.Today) || place == Place.Calendar, async () =>
        {
            var value = await catalog.CalendarAsync(token);
            token.ThrowIfCancellationRequested();
            calendar = value;
            return catalog.IsStale("calendar");
        });
        Add("season", visible.Contains(ShelfKind.Season) || suggested || spotlight, async () =>
        {
            var value = await catalog.SeasonAsync(year, quarter, token);
            token.ThrowIfCancellationRequested();
            season = value.Items;
            if (value.Limited) homeIssues["season"] = "季度资料不完整";
            return catalog.IsStale(value.CacheKey);
        });
        Add("ranking", visible.Contains(ShelfKind.Ranking), async () =>
        {
            var value = await catalog.RankingAsync(token);
            token.ThrowIfCancellationRequested();
            ranking = value;
            localRanking = false;
            return catalog.IsStale("ranking");
        });
        Add("recent", visible.Contains(ShelfKind.Recent), async () =>
        {
            // Bound the recent-broadcast preview to the most recently used public, in-progress shows.
            var ids = library.Entries.Where(e => e.LibraryId > 0 && e.Status == WatchStatus.Watching)
                .OrderByDescending(e => e.Modified).Select(e => e.Show.Id).Distinct().Take(16).ToList();
            bool stale = false;
            foreach (var group in ids.Chunk(3))
            {
                token.ThrowIfCancellationRequested();
                var rows = await Task.WhenAll(group.Select(async id =>
                {
                    try { return (id, result: await catalog.EpisodesAsync(id, token)); }
                    catch (HttpRequestException) { return (id, result: (List<CatalogEpisode>?)null); }
                }));
                token.ThrowIfCancellationRequested();
                foreach (var (id, result) in rows)
                {
                    if (result != null) recentDirectories[id] = result;
                    else homeIssues["recent"] = "部分分集暂时无法获取";
                    stale |= catalog.IsStale($"episodes-{id}-0");
                }
            }
            return stale;
        });

        await Task.WhenAll(jobs);
        if (token.IsCancellationRequested) return;
        if (rankingFailed && CatalogNetwork.Automatic && (localRanking || ranking.Count == 0) && visible.Contains(ShelfKind.Ranking))
        {
            // Keep a real (including stale) leaderboard when present. Never store a
            // filtered selection under the global ranking cache key.
            ranking = HomeLayout.TopRated(popular, season);
            localRanking = ranking.Count > 0;
            if (localRanking) homeIssues["ranking"] = "暂按人气与当季作品的评分排列";
        }
        busy = false;
        if (details == null && place is Place.Home or Place.Calendar or Place.Popular) Refresh();

        void Add(string name, bool needed, Func<Task<bool>> load)
        {
            if (only == null ? needed : only == name) jobs.Add(Run());
            async Task Run()
            {
                try
                {
                    bool stale = await load();
                    if (!token.IsCancellationRequested && stale) homeIssues[name] = "离线 · 显示上次内容";
                }
                catch (OperationCanceledException) when (token.IsCancellationRequested) { }
                catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or InvalidDataException)
                {
                    if (token.IsCancellationRequested) return;
                    if (name == "ranking") rankingFailed = true;
                    homeIssues[name] = "暂时无法更新";
                }
                if (!token.IsCancellationRequested && name == "popular" && details == null && place == Place.Home) Refresh();
            }
        }
    }

    private void StopOnlineDiscovery()
    {
        network.Cancel();
        recentDirectories.Clear();
        homeIssues.Clear();
        popular.Clear();
        calendar.Clear();
        ranking.Clear();
        localRanking = false;
        season.Clear();
        fullShelf.Clear();
        results.Clear();
        resultKey = "";
        busy = false;
    }

    private void HomeWarnings()
    {
        if (!library.Online || homeIssues.Count == 0) return;
        foreach (var (key, reason) in homeIssues)
        {
            string label = key switch
            {
                "popular" => "人气番剧", "calendar" => "放送时间表",
                "ranking" => "高分佳作", "season" => "当季新番", _ => "追番新集"
            };
            var retry = ButtonOf(Row(IconOf("repeat", 14, Amber),Text("重试",13,Amber).Gap(6)),
                "重试" + label, () =>
            {
                using var refresh = catalog.RefreshScope();
                FetchHome(key);
                Refresh();
            });
            retry.IsEnabled = !busy;
            Page.Children.Add(Row(Text($"{label}  ·  {reason}",13,Muted), retry.Gap(14)).Gap(Inset,14,Inset));
        }
    }
}
