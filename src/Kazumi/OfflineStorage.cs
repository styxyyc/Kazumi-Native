using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private async void ManageVideoStorage()
    {
        var ct = ShowSheet("视频空间管理");
        Dialog.Children.Add(DownloadBar(DownloadButton("返回下载队列", ShowDownloads),
            DownloadButton("媒体库副本", () => ManageCopies())));
        var report = Para("正在统计离线副本…").Gap(t: 4, b: 9);
        Dialog.Children.Add(report);
        var jobs = library.Downloads.Where(j => j.State == OfflineState.Ready).ToArray();
        var files = VideoFiles;
        var copies = new List<OfflineCopy>();
        var selected = new HashSet<Guid>();
        var snapshot = new Library { Downloads = [.. jobs] };
        int skipped = 0;
        foreach (var job in jobs)
        {
            if (ct.IsCancellationRequested) return;
            try
            {
                var copy = await Task.Run(() => files.Inventory(snapshot, job));
                if (ct.IsCancellationRequested) return;
                if (copy == null || !library.Downloads.Contains(job)) { skipped++; continue; }
                var owner = job.Owner(library);
                copies.Add(copy with
                {
                    Title = owner?.Show.Title ?? "已移除的作品",
                    Watched = owner?.Find(job.Number)?.Finished == true
                });
            }
            catch (Exception e) when (OfflineFailure(e)) { skipped++; }
        }
        if (ct.IsCancellationRequested) return;
        report.Text = $"已保存 {copies.Count} 集    ·    占用 {BytesLabel(copies.Sum(c => c.Bytes))}";
        Dialog.Children.Add(Para("只管理本应用下载的副本。原始视频、其他来源、观看进度和字幕保留。正在播放的剧集会跳过。", 13).Gap(b: 12));
        if (skipped > 0)
            Dialog.Children.Add(Para($"已跳过 {skipped} 个找不到或无法确认归属的副本。", 13, Amber).Gap(b: 10));
        if (copies.Count == 0) return;
        var actions = new WrapPanel();
        var summary = Text("", 14, Amber, true).Gap(t: 7, b: 12);
        var list = new StackPanel();
        Dialog.Children.Add(actions);
        Dialog.Children.Add(summary);
        Dialog.Children.Add(list);
        Draw();

        bool CanRemove(OfflineCopy copy) => copy.Job.Owner(library) is not { } entry || !OfflineBusy(entry, copy.Job.Number);

        void Draw()
        {
            actions.Children.Clear();
            list.Children.Clear();
            var eligible = copies.Where(CanRemove).ToArray();
            selected.IntersectWith(eligible.Select(c => c.Job.Id));
            bool all = selected.Count > 0 && selected.Count == eligible.Length;
            actions.Children.Add(DownloadButton(all ? "取消全选" : "全选", () =>
            {
                selected.Clear();
                if (!all) selected.UnionWith(eligible.Select(c => c.Job.Id));
                Draw();
            }));
            actions.Children.Add(DownloadButton("只选已看完", () =>
            {
                selected.Clear();
                selected.UnionWith(eligible.Where(c => c.Watched).Select(c => c.Job.Id));
                Draw();
            }));
            long size = eligible.Where(c => selected.Contains(c.Job.Id)).Sum(c => c.Bytes);
            summary.Text = $"已选 {selected.Count} 集    ·    预计释放 {BytesLabel(size)}";
            var remove = DownloadButton("移除所选", () =>
            {
                var targets = eligible.Where(c => selected.Contains(c.Job.Id)).ToArray();
                Confirm("移除离线副本", $"移除所选 {targets.Length} 集，预计释放 {BytesLabel(size)}。重新离线播放需要再次下载。", () => RemoveCopies(targets));
            }, true);
            remove.IsEnabled = selected.Count != 0;
            actions.Children.Add(remove);
            foreach (var group in copies.GroupBy(c => c.Job.LibraryId))
            {
                var ids = group.Where(CanRemove).Select(c => c.Job.Id).ToArray();
                bool picked = ids.Length > 0 && ids.All(selected.Contains);
                var header = new DockPanel();
                var toggle = DownloadButton(picked ? "取消整部" : "选择整部", () =>
                {
                    if (picked) selected.ExceptWith(ids); else selected.UnionWith(ids);
                    Draw();
                });
                toggle.IsEnabled = ids.Length > 0;
                DockPanel.SetDock(toggle, Dock.Right);
                header.Children.Add(toggle);
                header.Children.Add(Text(group.First().Title, 15, Pale, true).Gap(r: 8));
                list.Children.Add(Line().Gap(t: 6, b: 9));
                list.Children.Add(header);
                foreach (var copy in group.OrderBy(c => c.Job.Number))
                {
                    bool can = CanRemove(copy);
                    var id = copy.Job.Id;
                    bool chosen = selected.Contains(id);
                    string label = $"第 {copy.Job.Number} 集";
                    var row = new DockPanel();
                    var amount = Text(BytesLabel(copy.Bytes), 13, Muted);
                    DockPanel.SetDock(amount, Dock.Right);
                    row.Children.Add(amount);
                    row.Children.Add(IconOf(chosen ? "check" : "plus", 16, chosen ? Amber : Muted).Gap(r: 9));
                    row.Children.Add(Text(label + (!can ? "   ·   正在播放" : copy.Watched ? "   ·   已看完" : ""), 14));
                    var button = ButtonOf(row, copy.Title + " " + label, () =>
                    {
                        if (!selected.Remove(id)) selected.Add(id);
                        Draw();
                    }, chosen ? AccentFill : Surface);
                    button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                    button.Padding = new(13, 10, 13, 10);
                    button.IsEnabled = can;
                    list.Children.Add(button.Gap(b: 5));
                }
            }
        }
    }

    private async void RemoveCopies(IEnumerable<OfflineCopy> targets)
    {
        int count = 0, skipped = 0;
        foreach (var copy in targets)
        {
            if (library.Downloads.Contains(copy.Job) && await DropDownload(copy.Job)) count++;
            else skipped++;
        }
        Refresh();
        ManageVideoStorage();
        Notify(skipped == 0 ? $"已移除 {count} 个离线副本" : $"已移除 {count} 个，跳过 {skipped} 个正在使用或无法移除的副本。");
    }
}
