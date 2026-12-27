using Microsoft.Win32;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesWindow
    {
        private void DataSettings()
        {
            Group("Bangumi",
                Link("账号与收藏", "连接或导入", () => { Close(); main.OpenBangumiSettings(); }));
            Note("连接后可以导入动画收藏，在作品详情单独确认线上评分。");
            Group("媒体库",
                Link("导出备份", "JSON", () => { Close(); main.BackupMenu(); }),
                Link("导入并对照", "本机文件", () => { Close(); main.ImportBackup(); }),
                Link("WebDAV 同步", "手动对照", () => SelectPage(PreferencePage.WebDav)));
            Note("与 iPhone、iPad 和 Mac 共用媒体库 v1。可合并片单、追番状态、喜爱、分集进度和跳过时长。");
            Group("本机存储",
                Link("下载管理", "Ctrl + J", () => { Close(); main.ShowDownloads(); }),
                Link("视频空间管理", "查看占用", () => { Close(); main.ManageVideoStorage(); }));
            Note("只管理应用下载的离线副本。手动添加的原文件留在原处。");
        }
    }

    private void BackupMenu()
    {
        ShowSheet("导出媒体库");
        Dialog.Children.Add(Para("备份使用明文 JSON。请妥善保管文件，尤其是片单名称和观看记录。").Gap(b: 16));
        Dialog.Children.Add(Choice("library", "仅公开条目", "追番、片单、喜爱、分集进度和跳过时长", () => ExportBackup(true)));
        Dialog.Children.Add(Choice("drive", "包含个人作品", "额外保留个人作品名称、匹配资料和观看记录", () => ExportBackup(false)));
        Dialog.Children.Add(Para("不含视频、文件路径、播放链接、规则、搜索历史和账号凭据。只有本机来源且无收藏和进度的作品会略过。", 13).Gap(t: 9));
    }

    private async void ExportBackup(bool catalogOnly)
    {
        var picker = new SaveFileDialog
        {
            Title = "导出 Kazumi 媒体库", DefaultExt = ".json", Filter = "Kazumi 媒体库 (*.json)|*.json",
            AddExtension = true, OverwritePrompt = true,
            FileName = $"Kazumi-Library-{DateTime.Today:yyyy-MM-dd}{(catalogOnly ? "" : "-personal")}.json"
        };
        if (picker.ShowDialog(this) != true) return;
        var token = ShowSheet("导出媒体库");
        Dialog.Children.Add(Para("正在检查备份内容…"));
        try
        {
            var path = Path.GetFullPath(picker.FileName);
            if (!Path.GetExtension(path).Equals(".json", StringComparison.OrdinalIgnoreCase) ||
                path.StartsWith(Path.TrimEndingDirectorySeparator(Path.GetFullPath(dataRoot)) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("请选择应用数据目录以外的 JSON 文件。");
            // Persist any portable IDs assigned on first migration before sharing them with another device.
            if (!catalogOnly && library.Entries.Any(e => e.Private)) storage.Save(library);
            byte[] bytes = LibraryExchange.Export(library, catalogOnly);
            await Task.Run(() => WriteBackupFile(path, bytes, token), token);
            if (token.IsCancellationRequested) return;
            Dismiss();
            Notify("已导出备份 · " + Path.GetFileName(path));
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex) when (BackupError(ex))
        { if (!token.IsCancellationRequested) BackupFailed(ex, "无法导出备份，请检查保存位置和可用空间。"); }
    }

    internal static void WriteBackupFile(string path, byte[] bytes, CancellationToken token)
    {
        var temp = Path.Combine(Path.GetDirectoryName(path)!, $".kazumi-{Guid.NewGuid():N}.tmp");
        bool created = false;
        try
        {
            using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                stream.Write(bytes);
                stream.Flush(true);
            }
            token.ThrowIfCancellationRequested();
            File.Move(temp, path, true);
            created = false;
        }
        finally { if (created) File.Delete(temp); }
    }

    private async void ImportBackup()
    {
        var picker = new OpenFileDialog { Title = "选择 Kazumi 备份", Filter = "Kazumi 媒体库 (*.json)|*.json", CheckFileExists = true };
        if (picker.ShowDialog(this) != true) return;
        var token = ShowSheet("读取备份");
        Dialog.Children.Add(Para("正在读取所选文件…"));
        try
        {
            var bytes = await LibraryExchange.ReadFileAsync(picker.FileName, token);
            if (!token.IsCancellationRequested) PreviewBackup(bytes, false, note: Path.GetFileName(picker.FileName));
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch (Exception ex) when (BackupError(ex))
        { if (!token.IsCancellationRequested) BackupFailed(ex, "无法读取所选文件，请检查权限并重试。"); }
    }

    private static bool BackupError(Exception ex) => ex is InvalidDataException or IOException or UnauthorizedAccessException
        or HttpRequestException or TimeoutException or OperationCanceledException or ArgumentException or NotSupportedException;
    private void BackupFailed(Exception ex, string fallback, bool written = false)
    {
        ShowSheet(written ? "远端已保存，本机未合并" : "未更改本机媒体库");
        var message = ex is InvalidDataException or TimeoutException ? ex.Message : fallback;
        Dialog.Children.Add(Para(message + (written ? " 请重新对照后再合并到本机。" : "")));
        Dialog.Children.Add(Pill("知道了", null, Dismiss).Gap(t: 18));
    }

    private static string PreferenceSummary(LibraryComparison.Options opts)
    {
        var captions = new List<string> { StatusName(opts.Status) };
        if (opts.Favorite) captions.Add("喜爱");
        if (opts.Intro != 0) captions.Add($"片头 {opts.Intro} 秒");
        if (opts.Outro != 0) captions.Add($"片尾 {opts.Outro} 秒");
        return string.Join(" · ", captions);
    }

    internal async void PreviewBackup(byte[]? incoming, bool catalogOnly,
        Func<byte[], CancellationToken, Task>? writeBack = null, string? note = null)
    {
        string title = catalogOnly ? "WebDAV 对照" : "导入前对照";
        var token = ShowSheet(title);
        Dialog.Children.Add(Para("正在核对每集进度和收藏设置…"));
        LibraryComparison plan;
        try
        {
            var before = LibraryExchange.Export(library, catalogOnly);
            plan = await Task.Run(() => new LibraryComparison(before, incoming, catalogOnly), token);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { return; }
        catch (Exception ex) when (BackupError(ex))
        {
            if (!token.IsCancellationRequested) BackupFailed(ex, "无法对照媒体库，请核对备份后再试。");
            return;
        }
        if (token.IsCancellationRequested) return;
        var choices = new HashSet<long>();
        var label = catalogOnly ? "远端" : "备份";
        int page = 0;
        const int perPage = 10;
        Draw();

        void Draw()
        {
            Dialog.Children.Clear();
            SheetTitle.Text = title;
            SheetScroll.ScrollToTop();
            if (!string.IsNullOrEmpty(note)) Dialog.Children.Add(Para(note, 13).Gap(b: 13));
            var counts = new System.Windows.Controls.Primitives.UniformGrid { Columns = 3 };
            void Count(string value, string caption)
            {
                var column = new StackPanel();
                column.Children.Add(Text(value, 21, Pale, true));
                column.Children.Add(Text(caption, 13, Muted));
                counts.Children.Add(column.Gap(12, 10, 0, 12));
            }
            Count($"{plan.IncomingOnly} 部", $"仅在{label}");
            Count($"{plan.LocalOnly} 部", "仅在本机");
            Count($"{plan.NewGroups} 个", "新片单");
            Dialog.Children.Add(new Border { Background = Ink(Surface), CornerRadius = new(12), Child = counts });
            string summary = plan.IncomingProgress > 0 ? $"新增或更新 {plan.IncomingProgress} 集进度。" : "";
            if (plan.LocalProgress > 0) summary += $"保留本机较新的 {plan.LocalProgress} 集进度。";
            summary += "片单自动合并，已有作品会保留。";
            if (plan.IncomingPersonal != 0) summary += $" 包含 {plan.IncomingPersonal} 部个人作品。";
            Dialog.Children.Add(Para(summary, 13).Gap(0, 12, 0, 15));
            int total = plan.Conflicts.Count;
            if (total > 0)
            {
                Dialog.Children.Add(Text($"收藏与跳过设置 · {total} 处不同", 15, Pale, true).Gap(b: 4));
                Dialog.Children.Add(Para("默认保留本机。点选要使用的一行，分集进度仍按更新时间合并。", 13).Gap(b: 12));
                if (total > 1)
                {
                    var all = Row(Pill("全选本机", null, () => { choices.Clear(); Draw(); }),
                        Pill("全选" + label, null, () => { choices.UnionWith(plan.Conflicts.Select(c => c.Id)); Draw(); }).Gap(9));
                    Dialog.Children.Add(all.Gap(b: 12));
                }
                foreach (var c in plan.Conflicts.Skip(page * perPage).Take(perPage))
                {
                    Dialog.Children.Add(Text(c.Title, 14, Pale, true).Gap(t: 6, b: 5));
                    var pair = new StackPanel();
                    Dialog.Children.Add(pair.Gap(b: 10));
                    ShowChoice();

                    void ShowChoice()
                    {
                        pair.Children.Clear();
                        foreach (bool remote in new[] { false, true })
                        {
                            bool selected = choices.Contains(c.Id) == remote;
                            string name = remote ? label : "本机";
                            string value = PreferenceSummary(remote ? c.Incoming : c.Local);
                            var content = new DockPanel();
                            content.Children.Add(Text(name, 13, selected ? Amber : Muted, selected).Gap(r: 12));
                            var check = IconOf("check", 15, Amber);
                            check.Opacity = selected ? 1 : 0;
                            DockPanel.SetDock(check, Dock.Right);
                            content.Children.Add(check);
                            content.Children.Add(Text(value, 13));
                            var button = ButtonOf(content, $"{c.Title} · {name} · {value}", () =>
                            {
                                if (remote) choices.Add(c.Id); else choices.Remove(c.Id);
                                ShowChoice();
                            }, selected ? AccentFill : "#00000000");
                            button.Padding = new(10, 8, 10, 8);
                            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                            if (selected) AutomationProperties.SetItemStatus(button, "已选择");
                            pair.Children.Add(button);
                        }
                    }
                }
                if (total > perPage)
                {
                    var pages = Row();
                    if (page > 0) pages.Children.Add(Pill("上一页", "left", () => { page--; Draw(); }));
                    pages.Children.Add(Text($"{page+1} / {(total+perPage-1)/perPage}", 13, Muted).Gap(12, 0, 12));
                    if ((page+1)*perPage < total) pages.Children.Add(Pill("下一页", "right", () => { page++; Draw(); }));
                    Dialog.Children.Add(pages.Gap(b: 14));
                }
            }
            var actions = new WrapPanel();
            if (incoming != null)
                actions.Children.Add(Pill("合并到本机", null, () => Apply(false), true).Gap(r: 9, b: 8));
            if (incoming == null && !plan.HasLocalData)
                Dialog.Children.Add(Para("本机还没有可同步的公开作品或片单。", 13, Amber).Gap(b: 12));
            if (writeBack != null && (incoming != null || plan.HasLocalData))
                actions.Children.Add(Pill(incoming == null ? "创建远端备份" : "合并并写回", "cloud", () =>
                {
                    Dialog.Children.Clear();
                    SheetScroll.ScrollToTop();
                    SheetTitle.Text = incoming == null ? "创建远端备份？" : "确认写回 WebDAV？";
                    if (!string.IsNullOrEmpty(note)) Dialog.Children.Add(Para(note, 13).Gap(b: 12));
                    Dialog.Children.Add(Para("会将合并后的公开作品、进度、追番设置和片单保存为远端明文 JSON，成功后再应用到本机。请确认该目录只有受信任的人可读写。"));
                    if (total > 0) Dialog.Children.Add(Para($"冲突中采用远端 {choices.Count} 部，保留本机 {total-choices.Count} 部。", 13).Gap(t: 9));
                    Dialog.Children.Add(Row(Pill("确认写回", null, () => Apply(true), true), Pill("返回对照", null, Draw).Gap(9)).Gap(t: 18));
                }, incoming == null).Gap(r: 9, b: 8));
            actions.Children.Add(Pill("取消", null, Dismiss).Gap(b: 8));
            Dialog.Children.Add(actions);
        }

        async void Apply(bool upload)
        {
            if (token.IsCancellationRequested) return;
            var selected = choices.ToHashSet();
            Dialog.Children.Clear();
            SheetScroll.ScrollToTop();
            Dialog.Children.Add(Para(upload ? "正在核对并写回远端…" : "正在核对并合并本机媒体库…"));
            bool written = false;
            try
            {
                var result = await Task.Run(() => plan.Resolve(selected), token);
                token.ThrowIfCancellationRequested();
                if (upload)
                {
                    plan.CheckCurrent(library);
                    await writeBack!(result.Export(), token);
                    written = true;
                    token.ThrowIfCancellationRequested();
                }
                result.Commit(library, storage.Save);
                writeFailed = false;
                if (details is { } old) details = library.Entries.FirstOrDefault(e => e.LibraryId == old.LibraryId) ?? old;
                Dismiss();
                BuildRail();
                Refresh();
                RefreshPreferences();
                Notify(upload ? "WebDAV 与本机媒体库均已保存" : "已合并到本机媒体库");
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested)
            {
                if (upload && IsLoaded) Notify("本机未合并，请重新对照以确认远端状态。");
            }
            catch (Exception ex) when (BackupError(ex))
            {
                if (!token.IsCancellationRequested) BackupFailed(ex,
                    upload && !written ? "写回未确认，请重新对照远端后再试。" : "保存失败，请检查数据目录和可用空间。", written);
            }
        }
    }
}
