using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void PickEpisodeSource(Entry entry, int page = 0)
    {
        ShowSheet("逐集管理 · " + entry.Show.Title);
        PageSelect(Dialog, entry.Items.Count, page, p => PickEpisodeSource(entry, p));
        foreach (var item in entry.Items.Skip(page * PageSize).Take(PageSize))
            Dialog.Children.Add(Choice("screen", $"第 {item.Number} 集 · {item.Name}", $"{item.Sources.Count} 个来源",
                () => Sources(entry, item.Number)));
    }

    private const int PageSize = 30;
    private static void PageSelect(Panel panel, int total, int page, Action<int> change, int size = PageSize)
    {
        int pages = (total + size - 1) / size;
        if (pages <= 1) return;
        var previous = Pill("上一页", "left", () => change(page - 1));
        var next = Pill("下一页", "right", () => change(page + 1));
        previous.IsEnabled = page > 0;
        next.IsEnabled = page + 1 < pages;
        panel.Children.Add(Row(previous, Text($"{page + 1}  /  {pages}", 13, Muted).Gap(16, 0, 16), next).Gap(b:14));
    }

    private void ManageEpisode(Entry entry, Episode ep)
    {
        ShowSheet($"第 {ep.Number} 集 · 可用来源");
        Dialog.Children.Add(Para("点击来源立即切换。首选来源失败时会尝试下一项，切换不清除进度。").Gap(b:12));
        foreach (var source in ep.Sources)
        {
            var row = new DockPanel();
            var remove = Tool("trash", "移除此来源", () =>
                Confirm("移除此来源", "只移除本集的绑定，其他来源、观看进度和原文件会保留。", () =>
                {
                    entry.Unbind(ep, source);
                    library.Store(entry);
                    Save();
                    Refresh();
                    Sources(entry, ep.Number);
                })).Gap(8,0,0,7);
            DockPanel.SetDock(remove, Dock.Right);
            row.Children.Add(remove);
            if (Copies.CanRelink(source))
            {
                var relink = Tool("folder", "重新定位视频", () => RelinkVideo(entry, ep, source)).Gap(4, 0, 0, 7);
                DockPanel.SetDock(relink, Dock.Right);
                row.Children.Add(relink);
            }
            var choice = Choice(source.Online ? "link" : "file",
                source.Label == MediaStore.Label ? MediaStore.Label : source.Description,
                source == ep.Primary ? "首选 · 继续播放" : "设为首选并播放", () =>
                {
                    if (activePlayer?.IsPlayingEntry(entry, ep.Number) == true)
                    {
                        Dismiss();
                        activePlayer.ChooseSourceManually(source);
                        RevealPlayer();
                        return;
                    }
                    ep.Add(source with { AutoMatched = false }, true);
                    Save();
                    Play(entry, ep);
                });
            row.Children.Add(choice);
            Dialog.Children.Add(row);
        }
        Dialog.Children.Add(Pill("返回选源", "back", () => Sources(entry, ep.Number)).Gap(t:10));
    }

    private sealed class SearchRound(string keyword, List<RuleClient> providers)
    {
        internal string Keyword { get; } = keyword;
        internal List<RuleClient> Providers { get; } = providers;
        internal Dictionary<string, RuleSearchResult> Results { get; } = [];
        internal HashSet<string> Expanded { get; } = [];
    }

    private void ManualSearch(Entry entry, int number, List<RuleClient> providers,
        IReadOnlyList<RuleHit>? suggestions = null, SearchRound? round = null)
    {
        var ct = ShowSheet($"跨站搜索 · 第 {number} 集");
        var initial = round?.Keyword ?? (entry.Private ? "" : entry.Show.Title);
        var field = Field("确认要发往已启用网站的片名", initial, round == null);
        field.MaxLength = 160;
        var action = Pill("搜索", "search", Start, true);
        Dialog.Children.Add(Row(action, Pill("返回选源", "back", () => Sources(entry, number)).Gap(10)).Gap(b:14));
        var content = new StackPanel();
        Dialog.Children.Add(content);
        bool querying = false;
        field.KeyDown += (_, e) => { if (e.Key == Key.Enter) Start(); };
        field.TextChanged += (_, _) => Draw();
        Draw();

        void Start()
        {
            var term = field.Text.Trim();
            if (term.Length == 0) { Notify("请输入片名。"); return; }
            // A fresh sheet cancels outstanding requests and owns this search's UI.
            ManualSearch(entry, number, providers, null, new SearchRound(term, providers));
        }

        void Draw()
        {
            content.Children.Clear();
            if (field.Text.Trim() != initial) return;
            if (round == null)
            {
                if (suggestions?.Count > 0)
                {
                    content.Children.Add(Text("上次匹配的候选",14,Muted).Gap(b:10));
                    foreach (var hit in suggestions.Take(8))
                        content.Children.Add(Choice("screen", hit.Match.Title, hit.Client.Name,
                            () => Lines(entry, number, hit, () => ManualSearch(entry, number, providers, suggestions))));
                }
                content.Children.Add(Para("每轮查询最多三个来源，可单独重试失败的站点。").Gap(t:8));
                return;
            }
            var pending = round.Providers.Where(c => !round.Results.ContainsKey(c.Name)).ToList();
            if (querying)
                content.Children.Add(Para($"正在查询 · 已返回 {round.Results.Count} / {round.Providers.Count} 个来源").Gap(b:12));
            else if (pending.Count > 0)
                content.Children.Add(Pill($"继续搜索 · 剩余 {pending.Count} 个", "search", () => Search(pending.Take(3))).Gap(b:10));

            foreach (var client in round.Providers)
            {
                if (!round.Results.TryGetValue(client.Name, out var result)) continue;
                content.Children.Add(Text($"{client.Name}    ·    {result.Hits.Count} 条结果", 14, Muted, true).Gap(0,9,0,9));
                if (result.Error != null)
                {
                    var retry = Choice("repeat","重试这个来源",result.Error,() => Search([client]));
                    retry.IsEnabled = !querying;
                    content.Children.Add(retry);
                    continue;
                }
                var limit = round.Expanded.Contains(client.Name) ? 200 : 6;
                foreach (var hit in result.Hits.Take(limit))
                    content.Children.Add(Choice("screen", hit.Title, "", () => Lines(entry, number, new(client,hit),
                        () => ManualSearch(entry,number,providers,null,round))));
                if (result.Hits.Count > limit)
                    content.Children.Add(Pill("显示其余结果",null,() => { round.Expanded.Add(client.Name); Draw(); }));
            }
        }

        async void Search(IEnumerable<RuleClient> clients)
        {
            if (querying || round == null || ct.IsCancellationRequested) return;
            querying = true;
            Draw();
            try
            {
                await Task.WhenAll(clients.Select(async client =>
                {
                    var result = await SourceDiscovery.SearchAsync(client, round.Keyword, ct);
                    if (ct.IsCancellationRequested) return;
                    round.Results[client.Name] = result;
                    Draw();
                }));
            }
            catch (Exception e) when (SourceDiscovery.Recoverable(e))
            { if (!ct.IsCancellationRequested) Notify("搜索中断，请重试。"); }
            finally
            {
                querying = false;
                if (!ct.IsCancellationRequested) Draw();
            }
        }
        if (round?.Results.Count == 0) Search(providers.Take(3));
    }

    private async void Lines(Entry entry, int number, RuleHit hit, Action back)
    {
        var ct = ShowSheet("选择线路 · " + hit.Match.Title);
        Dialog.Children.Add(Pill("返回搜索", "back", back).Gap(b:14));
        var loading = Para("正在读取分集…");
        Dialog.Children.Add(loading);
        try
        {
            var lines = await hit.Client.EpisodesAsync(hit.Match.Key, ct);
            if (ct.IsCancellationRequested) return;
            Dialog.Children.Remove(loading);
            if (lines.Count == 0) Dialog.Children.Add(Para("来源未返回可以绑定的剧集。"));
            foreach (var item in lines)
            {
                var lineup = new SourceLineup(item);
                Dialog.Children.Add(Choice("link", item.Title, $"{item.Episodes.Count} 项 · " +
                    (lineup.Find(number) != null ? $"有第 {number} 集" : "需要核对集号"),
                    () => AssignLine(entry, number, hit, lineup, () => Lines(entry, number, hit, back))));
            }
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex))
        {
            if (ct.IsCancellationRequested) return;
            loading.Text = "无法读取分集，请稍后重试。";
            Dialog.Children.Add(Pill("重试", "repeat", () => Lines(entry, number, hit, back)).Gap(t:12));
        }
    }

    private void AssignLine(Entry entry, int number, RuleHit hit, SourceLineup line, Action back, int page = 0)
    {
        ShowSheet($"对应第 {number} 集 · {line.Name}");
        Dialog.Children.Add(Pill("返回线路", "back", back).Gap(b:12));
        var target = Field("目标集号", number.ToString());
        Dialog.Children.Add(Para(line.OrderOnly ? "此线路没有明确集号。请选择对应项，再确认是否按顺序编号。" :
            "选择与目标集对应的来源剧集。重复编号和特殊内容仅绑定单集。").Gap(b:12));
        PageSelect(Dialog, line.Items.Count, page, p => AssignLine(entry, Target(), hit, line, back, p));
        foreach (var item in line.Items.Skip(page * PageSize).Take(PageSize))
        {
            var label = line.OrderOnly ? $"顺序 {item.Index + 1}" : line.IsUnique(item)
                ? $"来源第 {item.Label} 集" : "仅单集";
            Dialog.Children.Add(Choice(item.Label == number && line.IsUnique(item) ? "check" : "screen", item.Source.Title, label, () =>
            {
                if (!int.TryParse(target.Text.Trim(), out var n) || n is < 1 or > 99999) { Notify("请输入有效的目标集号。"); return; }
                var map = line.Select(item, n, false);
                ShowSheet("确认对应关系");
                Dialog.Children.Add(Para($"《{entry.Show.Title}》第 {n} 集  ←  {item.Source.Title}\n{hit.Client.Name} · {line.Name} · {hit.Client.Host}").Gap(b:10));
                Dialog.Children.Add(Para("同集旧来源和进度会保留。请确认你有权访问此视频。").Gap(b:14));
                if (map.Count > 1)
                {
                    var summary = $"共 {map.Count} 集，范围 {map[0].Number}–{map[^1].Number}，偏移 {(item.Label ?? item.Index + 1) - n:+0;-0;0}";
                    Dialog.Children.Add(Choice("library", "按对应关系绑定整条线路并播放", summary, () => SaveMap(map, n)));
                }
                Dialog.Children.Add(Choice("play", "只绑定这一集并播放", $"目标第 {n} 集", () => SaveMap(line.Select(item,n,true), n)));
                Dialog.Children.Add(Pill("重新核对", "back", () => AssignLine(entry,n,hit,line,back,page)).Gap(t:8));
            }));
        }
        int Target() => int.TryParse(target.Text, out var n) && n is > 0 and <= 99999 ? n : number;
        void SaveMap(List<SourceMapping> map, int n)
        {
            var group = new ResolvedLine(hit,line,map).Episodes();
            Bind(entry,group,hit.Client.Name,true,n);
        }
    }
}
