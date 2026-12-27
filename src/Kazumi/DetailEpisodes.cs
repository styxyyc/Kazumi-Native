using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private static bool LargeEpisodeText()
    {
        try { return new global::Windows.UI.ViewManagement.UISettings().TextScaleFactor > 1.2; }
        catch (System.Runtime.InteropServices.COMException) { return SystemFonts.MessageFontSize > 15; }
    }

    private void DetailEpisodes(StackPanel section, Entry entry, List<CatalogEpisode> rows, CatalogEpisode current)
    {
        var heading = new DockPanel();
        heading.Children.Add(Row(Text("剧集", 17, bold: true),
            Text(rows.Count == 0 ? "" : rows.Count.ToString(), 14, Muted).Gap(l: 10)));
        var item = entry.Find(current.Number);
        string source = item?.Primary is { } choice
            ? choice.Rule != null ? choice.Description : choice.Online ? "播放链接" : "本地文件"
            : !entry.Private && library.AutoMatch && SourceDiscovery.Enabled(library).Any()
                ? "自动匹配视频源" : "选择视频源";
        var selector = ButtonOf(Row(Text(source, 13, Amber, true), IconOf("down", 13, Amber).Gap(l: 4)),
            "选择视频源", () => Sources(entry, current.Number));
        selector.MaxWidth = Math.Max(120, Interior / 2);
        selector.HorizontalAlignment = HorizontalAlignment.Right;
        selector.Height = 36;
        selector.ToolTip = current.FullLabel + "  ·  " + source;
        if (entry.Items.Any(x => x.Sources.Any(s => s.Online)))
        {
            var download = Tool("download", "选集下载", () => DownloadEpisodes(entry, current.Number), 34, 17, Amber);
            DockPanel.SetDock(download, Dock.Right);
            heading.Children.Add(download.Gap(l: 12));
        }
        heading.Children.Add(selector);
        section.Children.Add(heading);

        if (detailFailed || rows.Count == 0)
        {
            var note = detailWork != null ? "正在加载分集资料…" :
                detailFailed && rows.Count > 0 ? "暂时无法获取分集资料，已按现有集数列出。" :
                "暂无分集资料，可选择视频源或添加本地文件。";
            var message = Row(Text(note, 12, Muted));
            if (detailFailed && detailWork == null)
                message.Children.Add(ButtonOf(Text("重试", 12, Amber, true), "重试分集资料", () =>
                {
                    LoadDetailEpisodes(entry);
                    Refresh();
                }).Gap(l: 10));
            section.Children.Add(message.Gap(t: 8));
        }
        if (rows.Count == 0) return;

        var episodes = new StackPanel();
        section.Children.Add(episodes);
        Draw();

        void Draw()
        {
            episodes.Children.Clear();
            bool grid = detailGrid && rows.Count > 1;
            int size = grid ? 72 : 24;
            int pages = (rows.Count + size - 1) / size;
            int preferred = Math.Max(0, rows.FindIndex(ep => ep.Number == current.Number));
            if (detailPageIndex < 0)
                detailPageIndex = (detailReversed ? rows.Count - 1 - preferred : preferred) / size;
            detailPageIndex = Math.Min(detailPageIndex, pages - 1);
            CatalogEpisode At(int index) => rows[detailReversed ? rows.Count - 1 - index : index];
            string Range(int page)
            {
                int start = page * size, end = Math.Min(rows.Count, start + size) - 1;
                return start == end ? At(start).Label : $"{At(start).Ordinal} – {At(end).Ordinal}";
            }

            bool hasSynopsis = !grid && rows.Any(ep => ep.Synopsis.Length > 0);
            if (rows.Count > 1 || hasSynopsis)
            {
                var controls = new DockPanel { LastChildFill = false }.Gap(t: 9, b: 5);
                if (pages > 1)
                {
                    var back = Tool("left", "上一页", () => { detailPageIndex--; Draw(); }, 28, 15, Amber);
                    var next = Tool("right", "下一页", () => { detailPageIndex++; Draw(); }, 28, 15, Amber);
                    back.IsEnabled = detailPageIndex > 0;
                    next.IsEnabled = detailPageIndex + 1 < pages;
                    var range = ButtonOf(Row(Text(Range(detailPageIndex), 13, Amber, true),
                        IconOf("down", 12, Amber).Gap(l: 4)), "选择集数", () =>
                    {
                        ShowSheet("选择集数");
                        var ranges = new UniformGrid { Columns = 3 };
                        for (int i = 0; i < pages; i++)
                        {
                            int page = i;
                            var tab = Tab(Range(i), i == detailPageIndex, () =>
                            {
                                Dismiss();
                                detailPageIndex = page;
                                Draw();
                            });
                            ranges.Children.Add(tab.Gap(r: 5, b: 5));
                        }
                        Dialog.Children.Add(ranges);
                    });
                    range.Height = 32;
                    range.ToolTip = $"第 {detailPageIndex + 1} 页，共 {pages} 页";
                    controls.Children.Add(Row(back, range, next).Gap(r: 12));
                }
                if (hasSynopsis)
                {
                    var text = library.ShowEpisodeDescriptions ? "隐藏简介" : "显示简介";
                    controls.Children.Add(ButtonOf(Text(text, 12, Amber), text, () =>
                    {
                        library.ShowEpisodeDescriptions = !library.ShowEpisodeDescriptions;
                        Save();
                        Draw();
                    }));
                }

                var layout = Tool(grid ? "list" : "tiles", grid ? "列表选集" : "网格选集", () =>
                {
                    // Keep the first currently visible episode in the new range.
                    detailPageIndex = detailPageIndex * size / (grid ? 24 : 72);
                    detailGrid = !grid;
                    Draw();
                }, 40, 17, Amber);
                layout.SetResourceReference(StyleProperty, "Rounded");
                layout.Background = Ink(Fill);
                DockPanel.SetDock(layout, Dock.Right);
                if (rows.Count > 1) controls.Children.Add(layout);
                var sort = detailReversed ? "正序" : "倒序";
                var reorder = ButtonOf(Row(Text(detailReversed ? "↑" : "↓", 15, Amber),
                    Text(sort, 12, Amber).Gap(l: 6)), sort, () =>
                {
                    detailReversed = !detailReversed;
                    detailPageIndex = 0;
                    Draw();
                });
                DockPanel.SetDock(reorder, Dock.Right);
                if (rows.Count > 1) controls.Children.Add(reorder.Gap(r: 14));
                episodes.Children.Add(controls);
            }

            int columns = grid ? Math.Clamp((int)(Interior / 62), 4, 18)
                : rows.Count > 1 && Main.ActualWidth > 760 && !LargeEpisodeText() ? 2 : 1;
            double gap = grid ? 9 : columns == 2 ? 31 : 0;
            var items = new UniformGrid { Columns = columns }.Gap(t: grid ? 10 : 0, r: -gap);
            int start = detailPageIndex * size, end = Math.Min(rows.Count, start + size);
            for (int i = start; i < end; i++)
            {
                var ep = At(i);
                var view = DetailEpisodeRow(entry, ep, ep.Number == current.Number, grid);
                items.Children.Add(view.Gap(r: gap, b: grid ? 9 : 0));
            }
            episodes.Children.Add(items);
        }
    }

    private FrameworkElement DetailEpisodeRow(Entry entry, CatalogEpisode episode, bool selected, bool grid)
    {
        var item = entry.Find(episode.Number);
        var label = episode.FullLabel;
        var badge = new Grid { Height = 50, VerticalAlignment = VerticalAlignment.Center };
        var ordinal = Text(episode.Ordinal, episode.Ordinal.Length > 4 ? 12 : 15,
            selected ? OnAccent : Pale, true);
        ordinal.HorizontalAlignment = HorizontalAlignment.Center;
        var tile = new Border
        {
            Background = Ink(selected ? Amber : Fill),
            CornerRadius = new(13),
            Child = ordinal
        };
        badge.Children.Add(tile);
        if (!grid) LoadEpisodeStill(entry, episode.Number, tile, ordinal, selected);
        if (item?.Finished == true)
        {
            badge.Children.Add(new Border
            {
                Background = Ink(Amber), CornerRadius = new(9), Width = 17, Height = 17,
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Child = IconOf("check", 13, OnAccent)
            }.Gap(t: -3, r: -3));
        }
        else if (item is { Position: > 0, Duration: > 0 })
        {
            var track = new Grid { Height = 3, VerticalAlignment = VerticalAlignment.Bottom };
            var fraction = Math.Clamp((double)item.Position / item.Duration, 0, 1);
            track.ColumnDefinitions.Add(new() { Width = new(fraction, GridUnitType.Star) });
            track.ColumnDefinitions.Add(new() { Width = new(1 - fraction, GridUnitType.Star) });
            track.Children.Add(new Border { Background = Ink(selected ? OnAccent : Amber), CornerRadius = new(2) });
            badge.Children.Add(track.Gap(7, 0, 7, 5));
        }

        var line = new DockPanel();
        if (!grid)
        {
            badge.Width = 51;
            line.Children.Add(badge.Gap(r: 13));
            var content = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            content.Children.Add(Text(episode.Title.Length > 0 ? episode.Title : episode.Label, 13, Pale, true));
            if (library.ShowEpisodeDescriptions && episode.Synopsis.Length > 0)
            {
                var summary = Para(episode.Synopsis, 12, Muted);
                summary.LineHeight = 15;
                summary.MaxHeight = 30;
                content.Children.Add(summary.Gap(t: 3));
            }
            var info = EpisodeNotes(episode, item);
            if (info.Length > 0) content.Children.Add(Text(info, 12, Quiet).Gap(t: 3));
            line.Children.Add(content);
        }
        else line.Children.Add(badge);

        var button = ButtonOf(line, $"播放第 {episode.Ordinal} 集", () => PlayDetailEpisode(entry, episode));
        AutomationProperties.SetHelpText(button, label + " " + episode.Title);
        button.ToolTip = label + (episode.Title.Length > 0 ? "  ·  " + episode.Title : "") + "\n右键查看详情、标记进度或选择来源";
        button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        button.PreviewMouseRightButtonUp += (_, e) => { e.Handled = true; DetailEpisodeSheet(entry, episode); };
        button.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Apps || e.Key == Key.F10 && Keyboard.Modifiers == ModifierKeys.Shift)
            {
                e.Handled = true;
                DetailEpisodeSheet(entry, episode);
            }
        };
        if (grid) return button;
        button.Padding = new(0, 10, 0, 10);
        var row = new DockPanel();
        var more = Tool("more", episode.Label + "详情", () => DetailEpisodeSheet(entry, episode), 31, 20, Amber);
        DockPanel.SetDock(more, Dock.Right);
        row.Children.Add(more.Gap(l: 4));
        row.Children.Add(button);
        return new Border { Child = row, BorderThickness = new(0, 0, 0, 1), BorderBrush = Ink(Hairline) };
    }

    private static string EpisodeNotes(CatalogEpisode episode, Episode? item)
    {
        var notes = new List<string>();
        if (episode.HasAlternateNumber) notes.Add($"{(episode.LocalMapping ? "本地" : "本季")}第 {episode.Number} 集");
        if (episode.AirDate.Length > 0) notes.Add(episode.AirDate);
        if (episode.Seconds > 0)
            notes.Add(episode.Seconds < 60 ? $"{episode.Seconds} 秒" : $"{episode.Seconds / 60} 分钟");
        if (item?.Finished == true) notes.Add("已看完");
        else if (item?.Resume > 0) notes.Add(Clock(item.Resume));
        if (item?.HasSource == true && !item.Online) notes.Add("本地文件");
        return string.Join("  ·  ", notes);
    }

    private void DetailEpisodeSheet(Entry entry, CatalogEpisode episode)
    {
        var token = ShowSheet(episode.FullLabel);
        int subject = entry.Show.Id;
        var preview = new Border { CornerRadius = new(10), Height = 197, Visibility = Visibility.Collapsed };
        Dialog.Children.Add(preview.Gap(b: 14));
        LoadEpisodeStill(entry, episode.Number, preview);
        if (episode.Title.Length > 0) Dialog.Children.Add(Para(episode.Title, 17, Pale).Gap(b: 9));
        var item = entry.Find(episode.Number);
        var notes = EpisodeNotes(episode, item);
        if (notes.Length > 0) Dialog.Children.Add(Para(notes, 13).Gap(b: 12));
        if (episode.Synopsis.Length > 0)
        {
            Dialog.Children.Add(Para(episode.Synopsis, 14, Pale).Gap(b: 8));
            if (library.Online && entry.Show.Id > 0)
                Dialog.Children.Add(DetailLink("link", "翻译简介", () => TranslateSynopsis(episode.Synopsis)).Gap(b: 12));
        }
        if (item?.Primary is { } source) Dialog.Children.Add(Para(source.Description, 13).Gap(b: 12));
        var actions = new WrapPanel();
        Dialog.Children.Add(actions.Gap(t: 4));
        actions.Children.Add(Pill(item?.Resume > 0 && library.Resume ? "继续播放" : "播放", "play",
            () => PlayDetailEpisode(entry, episode), true).Gap(r: 9, b: 9));
        actions.Children.Add(Pill("选择来源", "screen", () => Sources(entry, episode.Number)).Gap(r: 9, b: 9));
        bool seen = item?.Finished == true;
        var mark = Pill(seen ? "标为未看" : "标为看过", "check", () =>
        {
            if (token.IsCancellationRequested || details != entry || entry.Show.Id != subject) return;
            var current = entry.Find(episode.Number);
            if (item != current || (current?.Finished == true) != seen)
            {
                DetailEpisodeSheet(entry, episode);
                Notify("本集的观看记录已更新，请重新选择。");
                return;
            }
            if (activePlayer?.IsPlayingEntry(entry, episode.Number) == true)
            {
                Notify("请先关闭本集播放，再标记进度。");
                return;
            }
            Dismiss();
            if (!entry.MarkWatched(episode.Number, !seen)) return;
            library.Store(entry);
            Save();
            Refresh();
            Notify(seen ? "已标为未看" : "已标为看过");
        }, active: seen);
        actions.Children.Add(mark.Gap(r: 9, b: 9));
        if (item?.Resume > 0 || seen || entry.IntroSeconds > 0)
            actions.Children.Add(Pill("从头播放", "repeat", () => PlayDetailEpisode(entry, episode, true)).Gap(r: 9, b: 9));
        AddEpisodeActions(entry, episode, actions);
    }

    partial void AddEpisodeActions(Entry entry, CatalogEpisode episode, WrapPanel actions);
}
