using System.Windows;
using System.Windows.Controls;

namespace Kazumi;

public partial class PlayerWindow
{
    internal Action<Episode>? MoreSources { get; init; }

    internal void OpenSources()
    {
        if (openMenu != SourceButton) ShowSources();
    }

    private async void ShowSources()
    {
        CancelRecovery();
        if (!ready && !stopped && run != null && !SyncplayActive && !AwayFromPlayer)
            EndSearch("请选择来源，或重试自动播放。");
        if (!ToggleMenu(SourceButton)) return;
        if (SyncplayActive || AwayFromPlayer)
        {
            Heading(SyncplayActive ? "退出一起看后可切换来源" : "返回本机播放后可切换来源");
            Option("返回播放", false, () => { });
            return;
        }
        var current = episode;
        var active = ready && !stopped ? chosen?.Source : null;
        long point = active != null ? position : resumeAt;
        long length = active != null ? duration : resumeDuration;
        using var lookup = new CancellationTokenSource(TimeSpan.FromSeconds(35));
        lineLookup = lookup;
        var header = new DockPanel { Margin = new Thickness(10, 5, 9, 9) };
        var title = new TextBlock { Text = $"第 {current.Number} 集", Foreground = System.Windows.Media.Brushes.White,
            FontSize = 14, FontWeight = FontWeights.SemiBold };
        header.Children.Add(title);
        var progress = new TextBlock { Text = "检测中…", Foreground = System.Windows.Media.Brushes.LightGray,
            FontSize = 12, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        header.Children.Add(progress);
        Options.Children.Add(header);
        var footer = new Border { Height = 1, Margin = new Thickness(8, 7, 8, 5),
            Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromArgb(32,255,255,255)) };
        if (active != null) Insert(active, null);
        Options.Children.Add(footer);
        var retry = Option("重新检测", false, ShowSources);
        retry.Visibility = Visibility.Collapsed;
        Option("更多来源…", false, () =>
        {
            if (MoreSources != null)
            {
                if (mini) ToggleMini();
                if (fullscreen) ToggleFullscreen();
                MoreSources(episode);
            }
            else Manual();
        });
        Reveal();
        int found = 0;
        try
        {
            await foreach (var route in sources.Reachable(current, point, length, active, true, _ => { }, lookup.Token))
            {
                if (!Current() || lookup.IsCancellationRequested) return;
                Insert(route.Choice.Source, route);
                found++;
                progress.Text = $"可切换 {found} 个 · 检测中";
            }
        }
        catch (Exception ex) when (SourceDiscovery.Recoverable(ex)) { }
        finally
        {
            if (Current())
            {
                progress.Text = found > 0 ? $"{found} 个可切换" : active == null ? "暂无可用来源" : "暂无其他可用来源";
                if (found == 0) retry.Visibility = Visibility.Visible;
                lineLookup = null;
            }
        }

        bool Current() => !closing && lineLookup == lookup && openMenu == SourceButton && episode == current;

        void Insert(PlaySource source, AvailableRoute? route)
        {
            var video = route == null ? VideoSize() : "";
            string info = route == null ? (video.Contains('×') ? video + "   当前" : "当前") : string.IsNullOrEmpty(route.Quality)
                ? route.Timing : $"{route.Quality}   {route.Timing}";
            var button = Option(source.Description + "  " + info, route == null, () =>
            {
                if (route != null && !closing && episode == current) PlayVerified(route.Choice);
            });
            var row = new DockPanel();
            var detail = new TextBlock { Text = info, FontSize = 12, VerticalAlignment = VerticalAlignment.Center,
                Foreground = route == null ? System.Windows.Media.Brushes.White : System.Windows.Media.Brushes.LightGray,
                Margin = new Thickness(10,0,0,0) };
            DockPanel.SetDock(detail, Dock.Right);
            row.Children.Add(detail);
            row.Children.Add(new TextBlock { Text = source.Description, VerticalAlignment = VerticalAlignment.Center,
                Foreground = System.Windows.Media.Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis });
            button.Height = 38;
            button.Padding = new Thickness(10,0,10,0);
            button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            button.Content = row;
            if (route != null)
            {
                Options.Children.Remove(button);
                Options.Children.Insert(Options.Children.IndexOf(footer), button);
            }
        }
    }

    internal void UpdateRoutePolicy(Episode item, PlaySource previous, PlaySource updated)
    {
        if (closing || item != episode || chosen?.Source != previous) return;
        StopTrials();
        chosen = chosen with { Source = updated };
    }

    internal void PlayVerified(StreamChoice option)
    {
        if (closing) return;
        var selected = option.Source with { AutoMatched = false };
        PlayEpisode(episode, selected, verified: option with { Source = selected });
    }
}
