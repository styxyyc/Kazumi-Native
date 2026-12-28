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
        ShowSheet($"第 {ep.Number} 集 · 已保存来源");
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
        if (!entry.Private && entry.Show.Id > 0 && library.AutoMatch &&
            ep.Primary is { Online: true, Rule: { Manual: false, Number: > 0, Offset: 0 } } current)
        {
            var toggle = current.CanProbe ? "本集优先使用当前线路" : "本集恢复自动选源";
            Dialog.Children.Add(Pill(toggle, null, () =>
            {
                if (ep.Primary == current)
                {
                    var updated = current with { AutoMatched = !current.CanProbe };
                    ep.Add(updated, true);
                    activePlayer?.UpdateRoutePolicy(ep, current, updated);
                    Save();
                }
                ManageEpisode(entry, ep);
            }).Gap(t:10));
        }
        Dialog.Children.Add(Pill("返回选源", "back", () => Sources(entry, ep.Number)).Gap(t:10));
    }

    private sealed class SearchRound(string keyword)
    {
        internal string Keyword { get; } = keyword;
        internal Dictionary<string, RuleSearchResult> Results { get; } = [];
        internal HashSet<string> Expanded { get; } = [];
        internal HashSet<string> Full { get; } = [];
        internal bool Previewed { get; set; }
    }

    private void ManualSearch(Entry entry, int number, List<RuleClient> providers,
        IReadOnlyList<RuleHit>? suggestions = null, SearchRound? round = null)
    {
        var ct = ShowSheet($"手动搜索 · 第 {number} 集");
        var initial = round?.Keyword ?? (entry.Private ? "" : entry.Show.Title);
        var search = new DockPanel();
        var field = new TextBox { Text = initial, MaxLength = 160 };
        var submit = Pill("搜索", null, Start, true);
        DockPanel.SetDock(submit, Dock.Right);
        search.Children.Add(submit.Gap(10));
        System.Windows.Automation.AutomationProperties.SetName(field, "搜索片名");
        search.Children.Add(field);
        Dialog.Children.Add(search.Gap(b:10));
        var status = Text($"只发送给已启用的 {providers.Count} 个来源",13,Muted);
        Dialog.Children.Add(status.Gap(b:8));
        var content = new StackPanel();
        Dialog.Children.Add(content);
        Dialog.Children.Add(Pill("返回", "back", () => SourceTools(entry, number, number, suggestions)).Gap(t:14));
        field.KeyDown += (_, e) => { if (e.Key == Key.Enter) { Start(); e.Handled = true; } };
        if (round == null) field.Loaded += (_,_) => { field.Focus(); field.SelectAll(); };

        void Start()
        {
            var term = field.Text.Trim();
            if (term.Length == 0) { Notify("请输入片名。"); return; }
            ManualSearch(entry, number, providers, null, new SearchRound(term));
        }

        void Result(Panel panel, RuleHit hit, bool showSource = false)
        {
            var row = new DockPanel();
            row.Children.Add(IconOf("play", 13, Amber).Gap(r:10));
            var title = hit.Match.Title + (showSource ? "  ·  " + hit.Client.Name : "");
            row.Children.Add(Text(title, 14));
            var pick = ButtonOf(row, "播放 " + title, () => Lines(entry, number, hit,
                () => ManualSearch(entry, number, providers, suggestions, round)));
            pick.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            pick.Padding = new Thickness(13, 9, 8, 9);
            pick.ToolTip = title;
            panel.Children.Add(pick);
        }

        if (round == null)
        {
            foreach (var hit in suggestions?.Take(8) ?? [])
                if (providers.Any(p => p.Name == hit.Client.Name && p.Host == hit.Client.Host)) Result(content, hit, true);
            return;
        }

        var slots = new SemaphoreSlim(3);
        var groups = new Dictionary<string,StackPanel>();
        foreach (var client in providers)
        {
            var panel = new StackPanel();
            groups.Add(client.Name, panel);
            content.Children.Add(panel);
            Draw(client);
        }
        foreach (var client in providers.Where(c => !round.Results.ContainsKey(c.Name))) Search(client);

        void Draw(RuleClient client)
        {
            var panel = groups[client.Name];
            panel.Children.Clear();
            string key = client.Name;
            var result = round.Results.GetValueOrDefault(key);
            bool expanded = round.Expanded.Contains(key);
            string info = result == null ? "搜索中…" : result.VerificationRequired ? "需要网页验证" :
                result.Error is { } error ? error.Split('，', '。')[0] :
                result.Hits.Count > 0 ? $"{result.Hits.Count} 个结果" : "无结果";
            var group = new DockPanel();
            var label = Text(info, 13, Muted);
            DockPanel.SetDock(label, Dock.Right);
            group.Children.Add(label.Gap(8));
            group.Children.Add(IconOf(expanded ? "down" : "right", 12, Muted).Gap(r:10));
            group.Children.Add(Text(key, 14, bold:true));
            var toggle = ButtonOf(group, $"{key} · {info}", () =>
            {
                if (!round.Expanded.Add(key)) round.Expanded.Remove(key);
                Draw(client);
            });
            toggle.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            toggle.Padding = new Thickness(6,10,8,10);
            panel.Children.Add(toggle);
            status.Text = round.Results.Count < providers.Count
                ? $"已返回 {round.Results.Count} / {providers.Count} 个来源"
                : $"共 {round.Results.Values.Sum(r => r.Hits.Count)} 个结果";
            if (!expanded || result == null) return;
            if (result.Hits.Count == 0)
            {
                panel.Children.Add(Para(result.Error ?? "试试原名或简称。",13).Gap(9,3,8,7));
                if (result.VerificationRequired && client.VerificationPage(round.Keyword) is { } page)
                    panel.Children.Add(Pill("打开站内验证", null, () =>
                        VerifySearch(client, page, client.CreateVerificationClient(), hits =>
                        {
                            if (hits != null) round.Results[key] = new(client, hits);
                            ManualSearch(entry, number, providers, suggestions, round);
                        }), true).Gap(9,2,0,8));
                panel.Children.Add(Pill("重试", "repeat", () => Search(client)).Gap(9,2,0,8));
                return;
            }
            foreach (var match in result.Hits.Take(round.Full.Contains(key) ? 200 : 5))
                Result(panel, new(client, match));
            if (result.Hits.Count > 5 && !round.Full.Contains(key))
                panel.Children.Add(Pill("展开更多", "down", () => { round.Full.Add(key); Draw(client); }).Gap(10,4,0,10));
        }

        async void Search(RuleClient client)
        {
            if (ct.IsCancellationRequested) return;
            round.Results.Remove(client.Name);
            Draw(client);
            try
            {
                await slots.WaitAsync(ct);
                RuleSearchResult result;
                try { result = await SourceDiscovery.SearchAsync(client, round.Keyword, ct); }
                finally { slots.Release(); }
                if (ct.IsCancellationRequested) return;
                round.Results[client.Name] = result;
                if (!round.Previewed && result.Hits.Count != 0)
                {
                    round.Previewed = true;
                    round.Expanded.Add(client.Name);
                }
                Draw(client);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        }
    }

    private async void Lines(Entry entry, int number, RuleHit hit, Action back)
    {
        var ct = ShowSheet($"第 {number} 集 · {hit.Client.Name}");
        Dialog.Children.Add(Text(hit.Match.Title,15,bold:true).Gap(b:10));
        var loading = Para("正在读取分集…");
        Dialog.Children.Add(loading);
        Dialog.Children.Add(Pill("返回搜索", "back", back).Gap(t:14));
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(ct);
        limit.CancelAfter(TimeSpan.FromSeconds(35));
        try
        {
            var lines = await hit.Client.EpisodesAsync(hit.Match.Key, limit.Token);
            if (ct.IsCancellationRequested) return;
            if (lines.Count == 0) { loading.Text = "本站没有返回分集。"; return; }

            void Map()
            {
                ShowSheet("手动对应集号");
                foreach (var item in lines)
                {
                    var lineup = new SourceLineup(item);
                    Dialog.Children.Add(Choice("link", item.Title, $"{item.Episodes.Count} 项",
                        () => AssignLine(entry, number, hit, lineup, Map)));
                }
                Dialog.Children.Add(Pill("返回搜索", "back", back).Gap(t:10));
            }
            Dialog.Children.Insert(2, Pill("手动对应集号", null, Map).Gap(t:14));
            var candidates = new List<ResolvedLine>();
            foreach (var group in lines.GroupBy(l => l.Title).Where(g => g.Count() == 1))
            {
                var line = new SourceLineup(group.Single());
                if (line.Find(number) is { } anchor)
                    candidates.Add(new(hit, line, line.Select(anchor, number, false)));
            }
            if (candidates.Count == 0) { loading.Text = "无法确认集号，请手动对应。"; return; }
            var target = entry.Find(number) ?? new Episode(number, $"第 {number} 集", "");
            var sources = PlaybackFor(entry);
            long point = library.Resume && playFromStart != (entry, number) ? target.Resume : 0;
            await foreach (var route in sources.Reachable(target, point, target.Duration, null, true,
                message => { if (!ct.IsCancellationRequested) loading.Text = message; }, limit.Token, candidates))
            {
                if (ct.IsCancellationRequested) return;
                Play(entry, target, verified: route.Choice);
                return;
            }
            if (!ct.IsCancellationRequested) loading.Text = "本集暂时无法播放，请尝试其他来源。";
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex))
        {
            if (ct.IsCancellationRequested) return;
            loading.Text = "未能读取可用线路。";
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
