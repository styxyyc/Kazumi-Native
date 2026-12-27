using Microsoft.Win32;
using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Kazumi;

public partial class PlayerWindow
{
    private void DanmakuMenu() => MediaMenu("弹幕", () =>
    {
        var style = library.Danmaku;
        Option($"显示弹幕   ·   {danmaku.Count} 条", style.Visible,
            () => { style.Visible = !style.Visible; save(); UpdateDanmaku(); DanmakuMenu(); });
        if (danmaku.Count > 0)
        {
            Option($"本集时间偏移   {danmakuDelay / 1000d:+0.0;-0.0;0} 秒", false, DanmakuTiming);
            DanmakuNote(danmakuTemporary ? "仅当前播放使用" : "本集已保留在本机");
        }
        Option("样式与屏蔽词", false, DanmakuAppearance);
        Heading("为当前集导入");
        Option("打开弹幕文件…", false, DanmakuFile);
        Option("输入 HTTPS 网址…", false, DanmakuUrl);
        if (style.OnlineEnabled)
            Option("搜索弹弹play 弹幕…", false, DanmakuQuery);
        else DanmakuNote("在线搜索可在设置的弹幕页启用。");
        if (danmaku.Count > 0 || episode.DanmakuCache != null)
            Option("移除本集弹幕…", false, () => MediaMenu("移除本集弹幕？", () =>
            {
                DanmakuNote("移除本机副本和偏移，保留导入时的原文件。");
                Option("确认移除", false, () =>
                {
                    danmakuLoad?.Cancel();
                    if (episode.DanmakuCache is { } key) RemoveCommentCopy(key);
                    episode.DanmakuCache = null;
                    episode.DanmakuOffset = danmakuDelay = 0;
                    danmaku = [];
                    ResetDanmakuFrame();
                    save();
                    DanmakuMenu();
                });
                Option("取消", false, DanmakuMenu);
            }));
    });

    private void DanmakuNote(string message) => Options.Children.Add(new TextBlock
    {
        Text = message, Foreground = Brushes.LightGray, FontSize = 12, TextWrapping = TextWrapping.Wrap,
        Margin = new(10, 5, 10, 9)
    });

    private TextBox DanmakuInput(string label, string initial, int length)
    {
        var field = new TextBox
        {
            Text = initial, MaxLength = length, BorderBrush = Brushes.DimGray, Foreground = Brushes.White,
            CaretBrush = Brushes.White, Background = Design.Ink("#22FFFFFF"), Margin = new(6, 4, 6, 8),
            Padding = new(8, 6, 8, 6)
        };
        AutomationProperties.SetName(field, label);
        Options.Children.Add(field);
        field.Loaded += (_, _) => { field.Focus(); field.SelectAll(); };
        return field;
    }

    private void DanmakuTiming() => MediaMenu("本集时间偏移", () =>
    {
        DanmakuNote("以秒为单位，正值延迟显示。范围为 −120 至 120 秒。");
        var value = DanmakuInput("弹幕时间偏移", (danmakuDelay / 1000d).ToString("0.###"), 9);
        Option("应用偏移", false, () =>
        {
            if (!double.TryParse(value.Text, NumberStyles.Float, CultureInfo.CurrentCulture, out double seconds)
                || !double.IsFinite(seconds) || seconds is < -120 or > 120)
            {
                Notify("请输入 −120 到 120 之间的秒数");
                DanmakuTiming();
                return;
            }
            SetOffset((int)Math.Round(seconds * 1000), true);
        });
        Option("提前 0.5 秒", false, () => SetOffset(danmakuDelay - 500));
        Option("延迟 0.5 秒", false, () => SetOffset(danmakuDelay + 500));
        Option("恢复同步", false, () => SetOffset(0, true));
        Option("返回弹幕", false, DanmakuMenu);

        void SetOffset(int value, bool done = false)
        {
            danmakuDelay = Math.Clamp(value, -120000, 120000);
            if (!danmakuTemporary)
            {
                episode.DanmakuOffset = danmakuDelay;
                save();
            }
            ResetDanmakuFrame();
            UpdateDanmaku();
            if (done) DanmakuMenu(); else DanmakuTiming();
        }
    });

    private void DanmakuAppearance() => MediaMenu("弹幕样式", () =>
    {
        var style = library.Danmaku;
        void Step(string label, int current, int min, int max, int interval, string unit, Action<int> change)
        {
            var row = new DockPanel { Margin = new(9, 5, 5, 5) };
            var stepper = DanmakuAccess.Stepper(label, current, min, max, interval, n => n + unit,
                n => { change(n); save(); UpdateDanmaku(); }, player: true);
            DockPanel.SetDock(stepper, Dock.Right);
            row.Children.Add(stepper);
            row.Children.Add(Design.Text(label, 13, "#FFFFFF"));
            Options.Children.Add(row);
        }

        Step("字号", style.FontSize, 12, 34, 1, "", n => style.FontSize = n);
        Step("最多行数", style.Rows, 1, 18, 1, " 行", n => style.Rows = n);
        Step("横穿时间", style.TravelSeconds, 4, 14, 1, " 秒", n => style.TravelSeconds = n);
        Step("不透明度", style.OpacityPercent, 15, 100, 5, "%", n => style.OpacityPercent = n);
        Option("隐藏固定弹幕", style.HideFixed, () =>
        {
            style.HideFixed = !style.HideFixed;
            save();
            UpdateDanmaku();
            DanmakuAppearance();
        });
        Option("编辑屏蔽词…", false, () => MediaMenu("弹幕屏蔽词", () =>
        {
            DanmakuNote("多个关键词用逗号隔开，最多 80 个。");
            var value = DanmakuInput("弹幕屏蔽词", style.BlockedWords, 4096);
            value.TextWrapping = TextWrapping.Wrap;
            value.MaxLines = 4;
            Option("保存", false, () =>
            {
                style.BlockedWords = value.Text;
                save();
                UpdateDanmaku();
                DanmakuAppearance();
            });
            Option("取消", false, DanmakuAppearance);
        }));
        Option("返回弹幕", false, DanmakuMenu);
    });

    private void DanmakuFile()
    {
        var dialog = new OpenFileDialog
        {
            Title = "导入本集弹幕",
            Filter = "弹幕文件 (*.xml, *.json)|*.xml;*.json|Bilibili XML|*.xml|弹弹 JSON|*.json",
            Multiselect = false, CheckFileExists = true
        };
        if (dialog.ShowDialog(this) == true)
            ImportDanmaku(ct => DanmakuFiles.ImportFileAsync(dialog.FileName, ct));
        else DanmakuMenu();
    }

    private void DanmakuUrl() => MediaMenu("HTTPS 弹幕网址", () =>
    {
        DanmakuNote("只获取你填写的公网 HTTPS 地址。最多 12 MiB，不保存原网址。");
        var url = DanmakuInput("弹幕网址", "", 8192);
        Option("确认导入", false, () =>
        {
            var address = url.Text.Trim();
            ImportDanmaku(ct => DanmakuFiles.ImportUrlAsync(address, ct));
        });
        Option("取消", false, DanmakuMenu);
    });

    private void ImportDanmaku(Func<CancellationToken, Task<List<DanmakuComment>>> load) =>
        DanmakuRequest("正在导入弹幕…", ct => InstallDanmaku(load, ct),
            count => Notify($"已导入 {count} 条弹幕"));

    private async void DanmakuRequest<T>(string status, Func<CancellationToken, Task<T>> task, Action<T> show)
    {
        danmakuAction?.Cancel();
        using var work = new CancellationTokenSource();
        danmakuAction = work;
        Button cancel = null!;
        MediaMenu(status, () => cancel = Option("取消", false, () => { work.Cancel(); DanmakuMenu(); }));
        void ClosedMenu(object sender, RoutedEventArgs args) => work.Cancel();
        cancel.Unloaded += ClosedMenu;
        try
        {
            var result = await task(work.Token);
            if (work.IsCancellationRequested || !Options.Children.Contains(cancel)) return;
            HideMenu();
            show(result);
        }
        catch (Exception ex) when (DanmakuAccess.Recoverable(ex))
        {
            if (work.IsCancellationRequested || !Options.Children.Contains(cancel)) return;
            MediaMenu("弹幕暂时不可用", () =>
            {
                DanmakuNote(DanmakuAccess.Reason(ex));
                Option("返回弹幕", false, DanmakuMenu);
            });
        }
        finally
        {
            cancel.Unloaded -= ClosedMenu;
            if (danmakuAction == work) danmakuAction = null;
        }
    }

    private void DanmakuQuery() => MediaMenu("搜索弹弹play 弹幕", () =>
    {
        DanmakuNote("点搜索后将作品名提交给弹弹play。选择作品和剧集时会提交相应编号。");
        var title = entry.Private || entry.Show.Id <= 0 ? "" : entry.Show.Title;
        var keyword = DanmakuInput("输入作品名", title, 200);
        Option("搜索", false, () =>
        {
            try
            {
                var service = DanmakuAccess.Open();
                var term = keyword.Text.Trim();
                DanmakuRequest("正在查找作品…", ct => service.SearchAsync(term, ct),
                    shows => DanmakuSeriesMenu(service, shows));
            }
            catch (Exception ex) when (DanmakuAccess.Recoverable(ex)) { Notify(DanmakuAccess.Reason(ex)); }
        });
        Option("取消", false, DanmakuMenu);
    });

    private void DanmakuSeriesMenu(DanmakuClient client, List<DanmakuSeries> shows) =>
        MediaMenu("选择作品", () =>
        {
            if (shows.Count == 0) DanmakuNote("没有找到作品，请换用完整片名。");
            Option("重新搜索", false, DanmakuQuery);
            foreach (var show in shows)
                Option(show.Title + (show.Format.Length == 0 ? "" : "  ·  " + show.Format), false, () =>
                    DanmakuRequest("正在加载剧集…", ct => client.EpisodesAsync(show.Id, ct),
                        items => DanmakuEpisodesMenu(client, shows, show, items)));
        });

    private void DanmakuEpisodesMenu(DanmakuClient client, List<DanmakuSeries> shows, DanmakuSeries show,
        List<DanmakuEpisode> items, int? offset = null)
    {
        const int size = 40;
        var suggested = DanmakuEpisode.Suggest(items, episode.Number);
        int first = offset ?? (suggested == null ? 0 : items.IndexOf(suggested) / size * size);
        string Caption(DanmakuEpisode ep) => ep.Number.Length == 0 ? ep.Title : $"第 {ep.Number} 集  {ep.Title}";
        MediaMenu("为第 " + episode.Number + " 集选择弹幕", () =>
        {
            Option("返回作品", false, () => DanmakuSeriesMenu(client, shows));
            if (items.Count == 0) DanmakuNote("这部作品没有可用剧集。");
            if (first != 0) Option("上一页", false, () => DanmakuEpisodesMenu(client, shows, show, items, first - size));
            foreach (var choice in items.Skip(first).Take(size))
            {
                Option(Caption(choice), suggested == choice, () => MediaMenu("确认导入本集弹幕？", () =>
                {
                    DanmakuNote($"{show.Title}\n{Caption(choice)}\n将请求弹弹play 剧集编号 {choice.Id} 的弹幕。");
                    Option("确认导入", false, () => ImportDanmaku(ct => client.CommentsAsync(choice.Id, ct)));
                    Option("取消", false, () => DanmakuEpisodesMenu(client, shows, show, items, first));
                }));
            }
            if (first + size < items.Count)
                Option("下一页", false, () => DanmakuEpisodesMenu(client, shows, show, items, first + size));
        });
    }
}
