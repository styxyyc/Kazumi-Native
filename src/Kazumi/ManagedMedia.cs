using Microsoft.Win32;
using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private MediaStore Copies => new(dataRoot);

    private void ManageCopies(int page = 0)
    {
        ShowSheet("媒体库副本");
        var copies = library.MediaCopies.AsEnumerable().Reverse().ToArray();
        var files = Copies;
        Dialog.Children.Add(DownloadButton("视频空间管理", ManageVideoStorage));
        Dialog.Children.Add(Para($"本地导入 {copies.Length} 个副本    ·    合计 {BytesLabel(copies.Sum(item => item.Size))}", 15, Pale).Gap(t: 8));
        Dialog.Children.Add(Para(copies.Length == 0 ? "在「核对剧集」选择「复制到媒体库」，就能在这里管理副本。" :
            "移除时会核对文件内容。原视频、其他来源和观看进度都会保留。", 13).Gap(t: 6, b: 12));
        page = Math.Clamp(page, 0, Math.Max(0, (copies.Length - 1) / PageSize));
        PageSelect(Dialog, copies.Length, page, ManageCopies);
        var owners = (from entry in library.Entries
                      from ep in entry.Items
                      from source in ep.Sources
                      where source.Label == MediaStore.Label
                      select (entry, ep, source)).ToLookup(row => row.source.Address, StringComparer.OrdinalIgnoreCase);
        foreach (var copy in copies.Skip(page * PageSize).Take(PageSize))
        {
            var owner = owners[files.Video(copy)].FirstOrDefault();
            string subtitle = copy.Subtitle == null ? "" : "    ·    含字幕";
            string title = owner.entry == null ? "已解除绑定" : $"{owner.entry.Show.Title}    ·    第 {owner.ep.Number} 集";
            string name = Path.GetFileName(copy.Original);
            string info = $"{name}    ·    {BytesLabel(copy.Size)}{subtitle}";
            var row = new DockPanel();
            var remove = Tool("trash", "移除副本", () =>
                Confirm("移除媒体库副本", $"移除「{name}」的副本，预计释放 {BytesLabel(copy.Size)}。原文件和进度保留。", () =>
                    RemoveMediaCopy(copy, page)));
            remove.IsEnabled = owner.entry == null || !OfflineBusy(owner.entry, owner.ep.Number);
            DockPanel.SetDock(remove, Dock.Right);
            row.Children.Add(remove.Gap(l: 8, b: 7));
            if (owner.entry != null)
                row.Children.Add(Choice("file", title, info, () => ManageEpisode(owner.entry, owner.ep)));
            else
                row.Children.Add(Para($"{title}\n{info}", 14).Gap(t: 8, b: 14));
            Dialog.Children.Add(row);
        }
    }

    private async void RemoveMediaCopy(MediaCopy copy, int page)
    {
        var ct = ShowSheet("正在核对副本内容");
        Dialog.Children.Add(Para("正在校验 " + Path.GetFileName(copy.Original)).Gap(b: 14));
        Dialog.Children.Add(Pill("取消", null, () => ManageCopies(page)));
        try
        {
            await Copies.RemoveAsync(library, copy, SaveDownloads, OfflineBusy, ct);
            if (ct.IsCancellationRequested) return;
            Refresh();
            ManageCopies(page);
            Notify("已移除副本，原文件和观看进度保留");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e) when (OfflineFailure(e))
        {
            if (ct.IsCancellationRequested) return;
            ManageCopies(page);
            Notify(e is InvalidDataException ? e.Message : "副本正在使用或无法写入，请稍后重试。");
        }
    }

    private async void RelinkVideo(Entry entry, Episode ep, PlaySource source)
    {
        if (OfflineBusy(entry, ep.Number)) { Notify("请先关闭正在播放这一集的播放器。"); return; }
        var picker = new OpenFileDialog
        {
            Title = $"重新定位第 {ep.Number} 集 · {Path.GetFileName(source.Address)}",
            Filter = VideoFileFilter
        };
        if (picker.ShowDialog(this) != true) return;
        string path = picker.FileName;
        var ct = ShowSheet("正在验证新位置");
        Dialog.Children.Add(Para(Path.GetFileName(path)).Gap(b: 12));
        Dialog.Children.Add(Pill("取消", null, () => ManageEpisode(entry, ep)));
        try
        {
            if (!MediaImport.IsVideo(path) || Copies.ManagedPath(path) ||
                await Task.Run(() => StreamProbe.Measure(path, ct), ct) == null)
                throw new InvalidDataException("请选择可以播放的原始视频文件。");
            if (ct.IsCancellationRequested) return;
            Copies.Relink(library, entry, ep, source, path, SaveDownloads, OfflineBusy);
            Refresh();
            ManageEpisode(entry, ep);
            Notify("已更新视频位置，观看进度保留");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e) when (OfflineFailure(e))
        {
            if (ct.IsCancellationRequested) return;
            ManageEpisode(entry, ep);
            Notify(e is InvalidDataException ? e.Message : "无法读取新位置，已保留原来的绑定。");
        }
    }
}
