using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private async void ImportBangumi()
    {
        if (!library.Online) { OpenBangumiSettings(); return; }
        var sheet = ShowSheet("导入动画收藏");
        using var work = CancellationTokenSource.CreateLinkedTokenSource(sheet, network.Token);
        var note = Para("正在核对账号…");
        Dialog.Children.Add(note);
        Dialog.Children.Add(Pill("取消", null, Dismiss).Gap(t: 14));
        try
        {
            var account = AccountAccess.Open();
            var progress = new Progress<int>(n => note.Text = $"正在读取动画收藏，已读取 {n} 部…");
            var collection = await account.CollectionsAsync(progress, work.Token);
            work.Token.ThrowIfCancellationRequested();
            account.EnsureCurrent();
            ReviewBangumi(account, collection);
        }
        catch (Exception error) when (AccountError(error))
        { if (!sheet.IsCancellationRequested) AccountProblem(error, ImportBangumi); }
    }

    private void ReviewBangumi(BangumiAccount account, BangumiCollection remote)
    {
        var preview = new CollectionImport(library, remote.Items);
        var sheet = ShowSheet("核对动画收藏");
        int conflicts = preview.Conflicts.Count, additions = preview.Additions.Count;
        Dialog.Children.Add(Text($"{remote.Profile.Nickname}   ·   UID {remote.Profile.Id}", 14, Pale, true));
        Dialog.Children.Add(Para($"可新增 {additions} 部，冲突 {conflicts} 部，已一致 {preview.Unchanged} 部。" +
            (remote.Skipped == 0 ? "" : $"另有 {remote.Skipped} 条资料不完整或不适用。"), 13).Gap(t: 6));
        if (conflicts + additions == 0)
        {
            Dialog.Children.Add(Para("没有需要导入的变更。").Gap(t: 14));
            Dialog.Children.Add(Pill("完成", "check", Dismiss).Gap(t: 15));
            return;
        }
        Dialog.Children.Add(Para("仅将勾选作品的线上追番状态写入本机。冲突默认保留本机状态。喜爱、片单、来源和分集进度都会保留。", 13).Gap(t: 6));
        var selected = preview.Additions.Select(x => x.Id).ToHashSet();
        var commit = Pill("导入到本机", "library", null, true);
        var count = Text("", 13, Muted);
        var tabs = Row();
        var page = new StackPanel();
        var controls = Row();
        bool showConflicts = conflicts > 0;
        Dialog.Children.Add(Row(commit, count.Gap(l: 15)).Gap(t: 14, b: 15));
        Dialog.Children.Add(tabs);
        var query = new TextBox { MaxLength = 120, ToolTip = "查找作品" };
        AutomationProperties.SetName(query, "查找作品");
        if (conflicts + additions > 10)
        {
            Dialog.Children.Add(Text("查找作品", 12, Muted).Gap(t: 12));
            Dialog.Children.Add(query.Gap(t: 5));
        }
        Dialog.Children.Add(controls.Gap(t: 8));
        Dialog.Children.Add(page.Gap(t: 7));
        query.TextChanged += (_, _) => Draw(0);
        commit.Click += (_, _) =>
        {
            if (sheet.IsCancellationRequested || selected.Count == 0) return;
            try
            {
                account.EnsureCurrent();
                int changed = preview.Apply(library, selected, storage.Save, details);
                writeFailed = false;
                Dismiss();
                BuildRail();
                Refresh();
                Notify($"已导入 {changed} 部动画的追番状态");
            }
            catch (Exception error) when (AccountError(error))
            {
                if (error is BangumiConflict) AccountProblem(error, ImportBangumi);
                else Notify(AccountMessage(error));
            }
        };
        Draw(0);

        void Draw(int offset)
        {
            const int size = 10;
            count.Text = $"已选 {selected.Count} 部";
            commit.IsEnabled = selected.Count > 0;
            tabs.Children.Clear();
            void Switch(bool conflict)
            {
                showConflicts = conflict;
                query.Clear();
                Draw(0);
            }
            if (conflicts > 0) tabs.Children.Add(Tab($"冲突 {conflicts}", showConflicts, () => Switch(true)));
            if (additions > 0) tabs.Children.Add(Tab($"新增 {additions}", !showConflicts, () => Switch(false)));
            string filter = query.Text.Trim();
            var rows = (showConflicts ? preview.Conflicts : preview.Additions).Where(x =>
                x.Remote.Show.Title.Contains(filter, StringComparison.OrdinalIgnoreCase) ||
                x.Remote.Show.Original.Contains(filter, StringComparison.OrdinalIgnoreCase)).ToList();
            controls.Children.Clear();
            page.Children.Clear();
            if (rows.Count == 0) { page.Children.Add(Text("没有找到符合条件的作品", 13, Muted)); return; }
            bool all = rows.All(x => selected.Contains(x.Id));
            controls.Children.Add(DetailLink(all ? "min" : "check",
                (all ? "取消全选" : "全部选中") + (filter.Length > 0 ? "搜索结果" : "此组"), () =>
                {
                    if (all) selected.ExceptWith(rows.Select(x => x.Id));
                    else selected.UnionWith(rows.Select(x => x.Id));
                    Draw(offset);
                }));
            if (rows.Count > size)
            {
                var back = Tool("left", "上一页", () => Draw(offset - size));
                var next = Tool("right", "下一页", () => Draw(offset + size));
                back.IsEnabled = offset > 0;
                next.IsEnabled = offset + size < rows.Count;
                controls.Children.Add(back.Gap(l: 22));
                controls.Children.Add(Text($"{offset / size + 1} / {(rows.Count + size - 1) / size}", 13, Muted));
                controls.Children.Add(next);
            }
            foreach (var change in rows.Skip(offset).Take(size))
            {
                bool useRemote = selected.Contains(change.Id);
                var line = new DockPanel();
                var mark = new Border
                {
                    Width = 21, Height = 21, CornerRadius = new(11),
                    Background = Ink(useRemote ? Amber : Fill),
                    Child = useRemote ? IconOf("check", 15, OnAccent) : null
                };
                line.Children.Add(mark.Gap(r: 12));
                var info = new StackPanel();
                info.Children.Add(Text(change.Remote.Show.Title, 14, Pale, true));
                string caption = $"本机 {StatusName(change.Before)}   →   线上 {StatusName(change.Remote.Status)}";
                info.Children.Add(Text(caption, 12, Muted).Gap(t: 3));
                line.Children.Add(info);
                var row = ButtonOf(line, (useRemote ? "取消导入 " : "采用线上 ") + change.Remote.Show.Title, () =>
                {
                    if (!selected.Add(change.Id)) selected.Remove(change.Id);
                    Draw(offset);
                });
                row.ToolTip = change.Remote.Show.Title + "\n" + caption;
                row.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                row.Padding = new(8, 7, 8, 7);
                page.Children.Add(row);
            }
        }
    }
}
