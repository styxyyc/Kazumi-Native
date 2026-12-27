using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    partial void AddEpisodeActions(Entry entry, CatalogEpisode episode, WrapPanel actions)
    {
        if (entry.Find(episode.Number) is not { } item) return;
        if (library.Downloads.Any(j => j.LibraryId == entry.LibraryId && j.Number == episode.Number))
            actions.Children.Add(Pill("下载队列", "download", ShowDownloads).Gap(r: 9, b: 9));
        else if (!item.Sources.Any(s => !s.Online && File.Exists(s.Address)) && OfflineJob.Candidates(library, item).Count > 0)
            actions.Children.Add(Pill("下载本集", "download", () => DownloadEpisodes(entry, episode.Number)).Gap(r: 9, b: 9));
    }

    private static string DownloadSite(PlaySource source)
    {
        var uri = new Uri(source.Address);
        return $"{uri.IdnHost}   ·   {(uri.AbsolutePath.EndsWith(".mp4", StringComparison.OrdinalIgnoreCase) ? "MP4" : "HLS")}";
    }

    private void DownloadEpisodes(Entry entry, int? initial = null)
    {
        const int count = 24;
        var rows = entry.Items.OrderBy(e => e.Number).ToArray();
        var inQueue = library.Downloads.Where(j => j.LibraryId == entry.LibraryId).ToDictionary(j => j.Number);
        var choices = OfflineJob.Choices(library, entry);
        var selected = new HashSet<int>();
        var candidates = rows.Where(ep => choices[ep.Number].Count > 0 && !inQueue.ContainsKey(ep.Number)
            && !ep.Sources.Any(s => !s.Online && File.Exists(s.Address))).ToDictionary(e => e.Number, e => choices[e.Number][0]);
        if (initial is int number && candidates.ContainsKey(number)) selected.Add(number);
        int page = Math.Max(0, Array.FindIndex(rows, e => e.Number == initial)) / count;
        int pages = (rows.Length + count - 1) / count;
        ShowSelection();

        void ShowSelection()
        {
            ShowSheet("选集下载");
            Dialog.Children.Add(Text(entry.Show.Title, 15, Pale, true).Gap(b: 8));
            Dialog.Children.Add(Para("仅支持已保存的公网 HTTPS 直链，跳过已有文件或任务的剧集。", 13).Gap(b: 12));
            var summary = Text("", 13, Muted);
            var controls = new WrapPanel();
            var list = new StackPanel();
            var begin = DownloadButton("开始下载", ConfirmSelection, true);
            var actions = new DockPanel();
            actions.Children.Add(DownloadBar(begin, DownloadButton("下载队列", ShowDownloads)));
            controls.HorizontalAlignment = HorizontalAlignment.Right;
            actions.Children.Add(controls);
            Dialog.Children.Add(actions);
            if (candidates.Count == 0)
            {
                Dialog.Children.Add(Para("没有可新增的直链。可以先为剧集添加 MP4 或点播 M3U8 来源。", 13, Amber).Gap(t: 6, b: 12));
                Dialog.Children.Add(DownloadButton("选择来源", () => Sources(entry, initial)));
            }
            Dialog.Children.Add(summary.Gap(t: 6, b: 7));
            Dialog.Children.Add(list);
            Draw();

            void Draw()
            {
                begin.IsEnabled = selected.Count > 0;
                summary.Text = $"已选 {selected.Count} 集    ·    可下载 {candidates.Count} 集";
                controls.Children.Clear();
                list.Children.Clear();
                var slice = rows.Skip(page * count).Take(count).ToArray();
                var numbers = slice.Select(ep => ep.Number).Where(candidates.ContainsKey).ToArray();
                if (candidates.Count > 0)
                {
                    if (numbers.Length > 0 && pages > 1)
                    {
                        bool all = numbers.All(selected.Contains);
                        controls.Children.Add(DownloadButton(all ? "取消本页" : "全选本页", () =>
                        {
                            if (all) selected.ExceptWith(numbers); else selected.UnionWith(numbers);
                            Draw();
                        }));
                    }
                    controls.Children.Add(DownloadButton("全选可用", () => { selected.UnionWith(candidates.Keys); Draw(); }));
                    controls.Children.Add(DownloadButton("清空", () => { selected.Clear(); Draw(); }));
                }
                if (pages > 1) list.Children.Add(DownloadPages(page, pages, n => { page = n; Draw(); SheetScroll.ScrollToTop(); }));
                foreach (var episode in slice)
                {
                    int n = episode.Number;
                    var row = new DockPanel();
                    bool available = candidates.TryGetValue(n, out var source);
                    bool on = selected.Contains(n);
                    string note = source != null ? DownloadSite(source) : inQueue.TryGetValue(n, out var job) ?
                        job.State == OfflineState.Ready ? "已保存" : "已在队列" :
                        episode.Sources.Any(s => !s.Online && File.Exists(s.Address)) ? "已在本机" : "没有可用直链";
                    if (available && choices[n].Count > 1)
                    {
                        var change = DownloadButton("来源", () => PickDownloadSource(choices[n], choice =>
                        {
                            candidates[n] = choice;
                            selected.Add(n);
                            ShowSelection();
                        }, ShowSelection));
                        DockPanel.SetDock(change, Dock.Right);
                        row.Children.Add(change.Gap(l: 7, b: 6));
                    }
                    var label = new StackPanel();
                    var number = $"第 {n} 集";
                    string name = episode.Name.Trim();
                    string caption = name.Length == 0 || name.Replace(" ", "") == $"第{n}集" ? number :
                        name.StartsWith(number, StringComparison.Ordinal) ? name : $"{number}    {name}";
                    label.Children.Add(Text(caption, 14, available ? Pale : Muted));
                    label.Children.Add(Text(note, 12, Muted).Gap(t: 3));
                    var body = new DockPanel();
                    body.Children.Add(IconOf(on ? "check" : available ? "plus" : "info", 17, on ? Amber : Muted).Gap(r: 10));
                    body.Children.Add(label);
                    var choose = ButtonOf(body, "选择第 " + n + " 集", () =>
                    {
                        if (!selected.Remove(n)) selected.Add(n);
                        Draw();
                    }, on ? AccentFill : Surface);
                    choose.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                    choose.Padding = new(11, 8, 11, 8);
                    choose.IsEnabled = available;
                    row.Children.Add(choose.Gap(b: 6));
                    list.Children.Add(row);
                }
            }
        }

        void ConfirmSelection()
        {
            var batch = selected.Order().Select(n => OfflineJob.For(entry, n, candidates[n])).ToArray();
            ConfirmDownloads(batch, null, ShowSelection);
        }
    }

    private void PickDownloadSource(IReadOnlyList<PlaySource> candidates, Action<PlaySource> pick, Action back)
    {
        ShowSheet("选择下载来源");
        Dialog.Children.Add(DownloadButton("返回", back));
        foreach (var item in candidates)
            Dialog.Children.Add(Choice("link", item.Label, DownloadSite(item), () => pick(item)));
    }

    private void ReplaceDownload(Entry owner, OfflineJob job)
    {
        if (owner.Find(job.Number) is not { } episode) { Notify("该集已被移除。"); return; }
        var choices = OfflineJob.Candidates(library, episode);
        PickDownloadSource(choices, source =>
            ConfirmDownloads([OfflineJob.For(owner, episode.Number, source)], job, ShowDownloads), ShowDownloads);
        Dialog.Children.Add(Choice("plus", "添加其他来源", "添加后可回到下载队列重新选择", () => Sources(owner, episode.Number)));
    }

    private void ConfirmDownloads(OfflineJob[] batch, OfflineJob? replacing, Action back)
    {
        ShowSheet("确认离线保存");
        Dialog.Children.Add(Para($"即将下载 {batch.Length} 集，单集上限 4 GiB。请确认有权保存这些视频，并留意网络流量和磁盘空间。", 15, Pale).Gap(b: 8));
        Dialog.Children.Add(Para("支持 MP4 和同站点的明文点播 HLS，不支持加密、直播、网页解析或独立音轨。校验能在本地播放后才添加为来源。", 13).Gap(b: 12));
        if (replacing != null)
            Dialog.Children.Add(Para("更换来源会移除本任务未完成的文件，并从头下载。", 13, Amber).Gap(b: 10));
        bool windows = false;
        if (batch is [var single] && SystemDownload.Eligible(single.Resolve(library)) != null)
        {
            var modes = new WrapPanel();
            var tip = Para("", 13);
            Dialog.Children.Add(modes);
            Dialog.Children.Add(tip.Gap(t: 7, b: 12));
            void Mode(bool useSystem)
            {
                windows = useSystem;
                modes.Children.Clear();
                modes.Children.Add(Tab("应用内下载", !windows, () => Mode(false)));
                modes.Children.Add(Tab("Windows 后台传输", windows, () => Mode(true)));
                tip.Text = windows
                    ? "轮到这集时，完整链接将交给 Windows BITS。保持登录即可在退出应用后继续下载，下次打开时验证入库。请只选择可信的公开 MP4。"
                    : "最小化后继续下载。退出应用时暂停，下次启动自动恢复。";
            }
            Mode(false);
        }
        Dialog.Children.Add(DownloadBar(DownloadButton("有权保存，加入队列", async () =>
        {
            try
            {
                if (replacing != null && batch.Any(job => job.Resolve(library) == null))
                    throw new InvalidDataException("已选来源发生变化，请重新选择。");
                if (replacing != null && !await DropDownload(replacing)) return;
                foreach (var job in batch) job.UseWindows = windows;
                OfflineJob.Enqueue(library, batch, SaveDownloads);
                ShowDownloads();
                PumpDownloads();
            }
            catch (Exception e) when (OfflineFailure(e)) { Notify(OfflineMessage(e)); }
        }, true), DownloadButton("返回", back)));
    }
}
