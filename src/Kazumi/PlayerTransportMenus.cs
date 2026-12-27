using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Automation;

namespace Kazumi;

public partial class PlayerWindow
{
    private TextBox TransportInput(string label, string initial = "")
    {
        var field = new TextBox
        {
            Style = new Style(typeof(TextBox)), Text = initial, ToolTip = label,
            FontSize = 13, Height = 32, VerticalContentAlignment = VerticalAlignment.Center,
            Margin = new Thickness(4, 0, 4, 6), Padding = new Thickness(7, 0, 7, 0),
            Background = new SolidColorBrush(Color.FromRgb(47, 54, 68)),
            Foreground = Brushes.White, CaretBrush = Brushes.White, BorderBrush = MenuSelection
        };
        AutomationProperties.SetName(field, label);
        Options.Children.Add(field);
        return field;
    }

    private void EpisodesClick(object sender, RoutedEventArgs e)
    {
        if (!ToggleMenu(sender)) return;
        Heading($"选集 · 共 {entry.Items.Count} 集");
        var search = TransportInput("搜索集号、标题或文件名");
        search.MaxLength = 120;
        var hint = TransportText("搜索集号、标题或文件名");
        hint.Margin = new Thickness(13, 0, 0, 6);
        hint.IsHitTestVisible = false;
        hint.Opacity = .65;
        Options.Children.Remove(search);
        Options.Children.Add(new Grid { Children = { search, hint } });
        int headerRows = Options.Children.Count;
        const int pageSize = 36;
        var rows = TransportQueue.Filter(entry.Items, "").ToList();
        int page = Math.Max(0, rows.FindIndex(r => r.Item == episode)) / pageSize;
        search.TextChanged += (_, _) =>
        {
            hint.Visibility = search.Text.Length == 0 ? Visibility.Visible : Visibility.Hidden;
            rows = TransportQueue.Filter(entry.Items, search.Text).ToList();
            page = 0;
            Render();
        };
        search.PreviewKeyDown += (_, key) =>
        {
            if (key.Key != Key.Enter) return;
            key.Handled = true;
            if (rows.FirstOrDefault(r => r.Item != null).Item is { } result)
            {
                HideMenu();
                SelectEpisode(result);
            }
        };
        Render();

        void SelectEpisode(Episode item)
        {
            if (entry.Find(item.Number) == item && (item != episode || stopped)) PlayEpisode(item);
        }

        void Render()
        {
            Options.Children.RemoveRange(headerRows, Options.Children.Count - headerRows);
            if (rows.Count == 0) Heading("没有匹配的剧集");
            if (page > 0)
                Options.Children.Add(TransportButton("上一页", () => { page--; Render(); }));
            foreach (var row in rows.Skip(page * pageSize).Take(pageSize))
            {
                if (row.Item is not { } item) { Heading(row.Gap!); continue; }
                bool active = item == episode;
                var elapsed = active && ready ? position : item.Position;
                var total = active && ready ? duration : item.Duration;
                var label = item.Name.Trim();
                string title = label.Length == 0 || label == $"第 {item.Number} 集"
                    ? $"第 {item.Number} 集" : $"{item.Number:00}    {label}";
                var button = Option(title, active, () => SelectEpisode(item));
                string detail = item.Finished && !(active && ready && !stopped) ? "已看完" :
                    elapsed == 0 ? "未观看" : total > 0 ? $"{Format(elapsed)} / {Format(total)}" : Format(elapsed);
                if (active && !stopped) detail = $"当前播放 · {detail}";
                if (!item.HasSource) detail += " · 待选源";
                var info = TransportText(detail, 11);
                info.Opacity = .72;
                info.Margin = new Thickness(0, 2, 0, 0);
                var content = new StackPanel { Children = { TransportText(title, 13), info } };
                if (total > 0 && elapsed > 0 && elapsed < total)
                {
                    var line = new Border { Background = Brushes.White, Height = 2,
                        HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 3, 0, 0) };
                    content.SizeChanged += (_, _) => line.Width = content.ActualWidth * elapsed / total;
                    content.Children.Add(line);
                }
                button.Content = content;
                button.Height = 51;
                button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                button.ToolTip = title + "\n" + detail;
                if (active && search.Text.Length == 0) button.Loaded += (_, _) => button.BringIntoView();
            }
            if ((page + 1) * pageSize < rows.Count)
                Options.Children.Add(TransportButton("下一页", () => { page++; Render(); }));
            MenuScroll.ScrollToTop();
        }
    }

    private void TimingMenu()
    {
        if (!ToggleMenu(MoreButton)) return;
        var work = entry;
        var length = duration;
        int intro = Math.Clamp(work.IntroSeconds, 0, 3600);
        int outro = Math.Clamp(work.OutroSeconds, 0, 3600);
        var error = TransportText("");
        Heading("仅此作品 · 使用当前画面标记");
        var opening = Editor(true, intro);
        var ending = Editor(false, outro);
        error.Visibility = Visibility.Collapsed;
        error.TextWrapping = TextWrapping.Wrap;
        error.Margin = new Thickness(6);
        Options.Children.Add(error);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
        actions.Children.Add(TransportButton("清空", () => opening.Text = ending.Text = "0"));
        actions.Children.Add(TransportButton("取消", HideMenu));
        actions.Children.Add(TransportButton("保存", () =>
        {
            if (!int.TryParse(opening.Text, out int start) || !int.TryParse(ending.Text, out int end) ||
                !PlaybackTiming.Fits(length, start, end))
            {
                error.Text = "请填 0–3600 秒，并保留超过 5 秒的正片。";
                error.Visibility = Visibility.Visible;
                error.BringIntoView();
                return;
            }
            work.IntroSeconds = start;
            work.OutroSeconds = end;
            work.Modified = DateTimeOffset.UtcNow;
            // Never interrupt playback when a user marks the exact frame where credits begin.
            overrideOutro = end > 0 && position >= length - end * 1000L;
            save();
            HideMenu();
            Notify("已保存本作品的片头片尾");
        }));
        Options.Children.Add(actions);

        TextBox Editor(bool isIntro, int seconds)
        {
            var name = isIntro ? "片头" : "片尾";
            Heading($"{name}时长（秒）");
            var input = TransportInput(name + "秒数", seconds.ToString());
            input.MaxLength = 4;
            input.Margin = new Thickness(3, 0, 0, 0);
            input.Width = 52;
            Options.Children.Remove(input);
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            void Adjust(int delta)
            {
                int.TryParse(input.Text, out int value);
                input.Text = Math.Clamp(value + delta, 0, 3600).ToString();
            }
            var tag = TransportButton(isIntro ? "标记结束" : "标记开始", () =>
            {
                long mark = isIntro ? position : length - position;
                if (mark is >= 0 and <= 3600000)
                {
                    input.Text = ((mark + 500) / 1000).ToString();
                    error.Visibility = Visibility.Collapsed;
                }
                else
                {
                    error.Text = $"{name}时长不能超过 3600 秒。";
                    error.Visibility = Visibility.Visible;
                }
            });
            tag.ToolTip = isIntro ? "将当前画面标为片头结束" : "将当前画面标为片尾开始";
            row.Children.Add(tag);
            row.Children.Add(TransportButton("−1", () => Adjust(-1)));
            row.Children.Add(input);
            row.Children.Add(TransportButton("+1", () => Adjust(1)));
            Options.Children.Add(row);
            return input;
        }
    }
}
