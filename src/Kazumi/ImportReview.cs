using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void ReviewImport(List<ImportItem> items, Entry? target, int? targetNumber)
    {
        var review = new FolderReview(items, target, targetNumber, library.ImportSubtitles);
        var unavailable = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        int page = 0;
        bool copy = false;
        CopyRequest[] Requests() => review.Plan().Chosen.Select(row =>
            new CopyRequest(row.Item.Path, review.IncludeSubtitles ? review.Subtitles[row.Item.Path] : null)).ToArray();
        const int pageSize = 36;
        Review();

        void Review()
        {
            var open = ShowSheet("核对剧集");
            int revision = 0;
            if (target == null && library.Entries.Any(e => e.Private))
                Dialog.Children.Add(Choice("library", "添加到", review.Target?.Show.Title ?? "新作品", ChooseTarget));
            if (review.Target == null)
            {
                var title = Field("作品名称", review.Title);
                title.MaxLength = 180;
                title.TextChanged += (_, _) => review.Title = title.Text;
            }
            else if (target != null) Dialog.Children.Add(Text(target.Show.Title, 16, bold: true).Gap(b: 10));

            var modes = new WrapPanel();
            if (items.Any(i => i.OriginalNumber > 0))
                modes.Children.Add(Tab("保留文件集号", review.KeepNumbers, () =>
                {
                    review.KeepNumbers = true;
                    review.AddAlternatives = false;
                    Review();
                }));
            modes.Children.Add(Tab("连续编号", !review.KeepNumbers, () => { review.KeepNumbers = false; Review(); }));
            if (review.Target != null)
                modes.Children.Add(Tab("接着添加", false, () => { review.Append(); Review(); }));
            Dialog.Children.Add(modes.Gap(b: 8));
            var first = review.KeepNumbers ? null : Field("起始集号", review.First.ToString());

            var tools = new WrapPanel();
            Dialog.Children.Add(tools);
            var summary = Para("", 13);
            Dialog.Children.Add(summary.Gap(0, 7, 0, 6));
            var issue = Para("", 13, Amber);
            Dialog.Children.Add(issue.Gap(b: 6));
            var list = new StackPanel();
            var scroller = new ScrollViewer
            {
                Content = list, MaxHeight = 217, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
            };
            Dialog.Children.Add(scroller);
            var pages = Row();
            Dialog.Children.Add(pages);
            var play = Pill("导入并播放", "play", () => Verify(true), true);
            var add = Pill("仅入库", null, () => Verify(false));
            var storageMode = new WrapPanel();
            storageMode.Children.Add(Tab("引用原文件", !copy, () => { copy = false; Review(); }));
            storageMode.Children.Add(Tab("复制到媒体库", copy, () => { copy = true; Review(); }));
            Dialog.Children.Add(storageMode.Gap(t: 10));
            var note = Para("", 12);
            Dialog.Children.Add(note.Gap(t: 6));
            Dialog.Children.Add(Row(play, add.Gap(10), Pill("取消", null, Dismiss).Gap(10)).Gap(t: 14));
            if (first != null)
            {
                first.MaxLength = 5;
                first.TextChanged += (_, _) =>
                {
                    review.First = int.TryParse(first.Text, out int n) ? n : 0;
                    review.AddAlternatives = items.Count == 1 && review.First == targetNumber;
                    Draw();
                };
            }
            Draw();

            async void Estimate(int request, CopyRequest[] rows)
            {
                note.Text = "正在计算所需空间…";
                try
                {
                    var size = await Task.Run(() => Copies.Estimate(rows), open);
                    if (open.IsCancellationRequested || revision != request) return;
                    bool enough = size.Required <= size.Available;
                    note.Text = $"所需 {BytesLabel(size.Required)}    ·    可用 {BytesLabel(size.Available)}（预留 256 MiB）" +
                        (enough ? "    ·    原文件保留" : "    ·    空间不足，请减少选择");
                    play.IsEnabled = add.IsEnabled = enough;
                }
                catch (OperationCanceledException) when (open.IsCancellationRequested) { }
                catch (Exception e) when (OfflineFailure(e) || e is OverflowException)
                {
                    if (revision == request && !open.IsCancellationRequested)
                        note.Text = e is InvalidDataException ? e.Message : "无法估算空间，请检查文件或改用引用原文件。";
                }
            }

            void Draw()
            {
                var plan = review.Plan();
                var chosen = plan.Chosen.ToArray();
                int selected = chosen.Length;
                var bad = chosen.Count(r => unavailable.Contains(r.Item.Path));
                int request = ++revision;
                play.IsEnabled = add.IsEnabled = plan.Ready && !copy;
                note.Text = copy ? "复制视频与所选字幕，并保留原文件。" : "导入前会逐个静音验证视频。请保留原文件。";
                if (copy && plan.Ready) Estimate(request, Requests());
                summary.Text = $"已选 {selected} / {items.Count} 个视频" +
                    (review.IncludeSubtitles ? $"    ·    {chosen.Count(r => r.Item.SubtitleOptions.Count != 0)} 集有同名字幕" : "") +
                    (plan.Gaps > 0 ? $"    ·    缺 {plan.Gaps} 集" : "");
                issue.Text = plan.Issue ?? (bad > 0 ? $"有 {bad} 个文件未通过验证，可排除后继续或重新验证。" :
                    review.AddAlternatives && chosen.Any(r => r.Occupied) ? "同集已有本地来源，本次新增为首选，保留原来源和进度。" :
                    plan.Gaps > 0 ? "自动连播遇到缺集会停下。" : "");
                issue.Visibility = issue.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
                tools.Children.Clear();
                tools.Children.Add(ActionButton(selected == items.Count ? "取消全选" : "全选", () =>
                {
                    review.Selected.Clear();
                    if (selected != items.Count) review.Selected.UnionWith(items.Select(x => x.Path));
                    Draw();
                }));
                if (items.Any(i => i.SubtitleOptions.Count > 0))
                    tools.Children.Add(ActionButton("导入同名字幕", () =>
                    {
                        review.IncludeSubtitles = !review.IncludeSubtitles;
                        Draw();
                    }, review.IncludeSubtitles));
                if (chosen.Any(r => r.ExistingFile || review.KeepNumbers && r.Occupied))
                    tools.Children.Add(ActionButton("跳过已有", () => { review.SkipExisting(); Draw(); }));
                if (bad > 0) tools.Children.Add(ActionButton("排除失败项", () =>
                {
                    review.Selected.ExceptWith(unavailable);
                    Draw();
                }));

                list.Children.Clear();
                foreach (var row in plan.Rows.Skip(page * pageSize).Take(pageSize))
                {
                    var item = row.Item;
                    var line = new DockPanel();
                    var file = Path.GetFileName(item.Path);
                    var select = Tool(row.Selected ? "check" : "plus", (row.Selected ? "排除 " : "选中 ") + file,
                        () =>
                        {
                            if (!review.Selected.Remove(item.Path)) review.Selected.Add(item.Path);
                            Draw();
                        }, 26, 15, row.Selected ? Amber : Muted);
                    select.Background = Ink(row.Selected ? AccentFill : Fill);
                    line.Children.Add(select.Gap(r: 8));
                    bool conflict = row.ExistingFile || row.Occupied && !review.AddAlternatives;
                    var number = Text(!row.Selected ? "—" : row.Number <= 0 ? "?" : row.Number.ToString("00"), 13, Amber, true);
                    number.MinWidth = 25;
                    line.Children.Add(number.Gap(r: 6));
                    if (review.IncludeSubtitles && row.Selected && item.SubtitleOptions.Count > 0)
                    {
                        var selector = SubtitlePicker(item with { Number = row.Number }, review.Subtitles, () => { if (copy) Draw(); });
                        DockPanel.SetDock(selector, Dock.Right);
                        line.Children.Add(selector);
                    }
                    var label = new StackPanel { VerticalAlignment = VerticalAlignment.Center, ToolTip = item.Path };
                    label.Children.Add(Text(file, 13, row.Selected ? Pale : Quiet));
                    if (unavailable.Contains(item.Path)) label.Children.Add(Text("无法解码视频", 12, Amber));
                    else if (conflict && row.Selected) label.Children.Add(Text(row.ExistingFile ? "文件已入库" : "已有本地来源", 12, Amber));
                    line.Children.Add(label);
                    list.Children.Add(line.Gap(t: 4, b: 4));
                }
                pages.Children.Clear();
                int total = (items.Count + pageSize - 1) / pageSize;
                if (total > 1)
                {
                    var back = Tool("left", "上一页", () => { page--; Draw(); scroller.ScrollToTop(); });
                    var next = Tool("right", "下一页", () => { page++; Draw(); scroller.ScrollToTop(); });
                    back.IsEnabled = page > 0;
                    next.IsEnabled = page + 1 < total;
                    pages.Children.Add(back);
                    pages.Children.Add(Text($"{page + 1} / {total}", 13, Muted).Gap(9, 0, 9));
                    pages.Children.Add(next);
                }
            }
        }

        void ChooseTarget()
        {
            ShowSheet("添加到");
            Dialog.Children.Add(Choice("plus", "新作品", review.Title, () => { review.Attach(null); Review(); }));
            var search = Field("筛选已有本地作品");
            var results = new StackPanel();
            Dialog.Children.Add(results);
            search.TextChanged += (_, _) => Filter();
            Filter();
            void Filter()
            {
                results.Children.Clear();
                foreach (var entry in library.Entries.Where(e => e.Private && e.Show.Title.Contains(search.Text.Trim(),
                    StringComparison.OrdinalIgnoreCase)).OrderByDescending(e => e.Modified))
                    results.Children.Add(Choice("folder", entry.Show.Title, $"已记录 {entry.Items.Count} 集", () =>
                    {
                        review.Attach(entry);
                        Review();
                    }));
                if (results.Children.Count == 0) results.Children.Add(Para("未找到匹配的本地作品。"));
            }
        }

        async void Verify(bool play)
        {
            if (review.Target == null && string.IsNullOrWhiteSpace(review.Title)) { Notify("请填写作品名称。"); return; }
            var ct = ShowSheet("正在验证视频");
            var progress = Para("", 14, Pale);
            Dialog.Children.Add(progress.Gap(b: 14));
            Dialog.Children.Add(Pill("取消导入", null, Review));
            (Entry Entry, List<Episode> Episodes) result;
            try
            {
                var failed = await review.VerifyAsync((file, token) => Task.Run(async () =>
                    File.Exists(file) && await StreamProbe.Measure(file, token) != null, token),
                    (index, total, file) => progress.Text = $"{index} / {total}    {Path.GetFileName(file)}", ct);
                if (ct.IsCancellationRequested) return;
                // The first file can disappear while later episodes are being checked.
                failed.AddRange(review.Plan().Chosen.Select(r => r.Item.Path).Where(file => !File.Exists(file)));
                unavailable.Clear();
                unavailable.UnionWith(failed);
                if (failed.Count != 0)
                {
                    page = review.Items.TakeWhile(i => !unavailable.Contains(i.Path)).Count() / pageSize;
                    Review();
                    return;
                }
                var rows = Requests();
                var report = new Progress<FileCopyProgress>(p =>
                {
                    if (!ct.IsCancellationRequested)
                        progress.Text = $"正在复制 {p.Name}    ·    {BytesLabel(p.Done)} / {BytesLabel(p.Total)}";
                });
                using var batch = copy ? await Task.Run(() => Copies.StageAsync(rows, report, ct), ct) : null;
                ct.ThrowIfCancellationRequested();
                result = review.Commit(library, storage.Save, batch);
                writeFailed = false;
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or
                ArgumentException or InvalidOperationException or NotSupportedException or OverflowException)
            {
                if (ct.IsCancellationRequested) return;
                Review();
                Notify(e is InvalidDataException ? e.Message : "未能完成导入，已保留原媒体库。请检查文件和磁盘权限。");
                return;
            }
            Dismiss();
            Open(result.Entry);
            if (play) Play(result.Entry, result.Entry.Find(result.Episodes[0].Number), result.Episodes);
        }

        static Button ActionButton(string label, Action action, bool active = false)
        {
            var row = Row();
            if (active) row.Children.Add(IconOf("check", 14, Amber).Gap(r: 4));
            row.Children.Add(Text(label, 13, active ? Amber : Pale));
            var b = ButtonOf(row, label, action, active ? AccentFill : Fill);
            b.Padding = new(10, 6, 10, 6);
            return b.Gap(r: 6, b: 4);
        }
    }
}
