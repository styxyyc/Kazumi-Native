using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;

namespace Kazumi;

public partial class PlayerWindow
{
    private static readonly Brush MenuSelection = new SolidColorBrush(Color.FromArgb(44, 255, 255, 255));
    private bool mini;
    private bool controlsShown = true;
    private DesktopPlacement.Bounds previousBounds;
    private WindowState previousState;
    private bool previousTopmost;
    private Episode? Previous => entry.Items.FirstOrDefault(item => item.Number == episode.Number - 1);

    private void RefreshEpisodeControls()
    {
        EpisodeLabel.Text = episode.Name != entry.Show.Title ? episode.Name : entry.Show.Id == 0 ? "原创静音测试片" : "";
        EpisodeLabel.Visibility = EpisodeLabel.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        Title = (EpisodeLabel.Text.Length == 0 ? entry.Show.Title : $"{entry.Show.Title} · {EpisodeLabel.Text}") + "  —  Kazumi";
        SourceButton.Visibility = entry.Show.Id == 0 ? Visibility.Collapsed : Visibility.Visible;
        PreviousButton.IsEnabled = Previous != null;
        PreviousButton.ToolTip = Previous is { } previous ? $"上一集  {previous.Name}    PgUp" : "没有相邻的上一集";
        NextButton.IsEnabled = Next != null;
        NextButton.ToolTip = Next is { } next ? $"下一集  {next.Name}    PgDn" : "没有相邻的下一集";
        LayoutTransport();
    }

    private void LayoutPlayer(object sender, SizeChangedEventArgs e)
    {
        LayoutTransport();
        if (openMenu != null) PositionMenu();
    }

    private void LayoutTransport()
    {
        bool compact = Overlay.ActualWidth < 610;
        bool wide = Overlay.ActualWidth > 808;
        BottomBar.Margin = compact ? new Thickness(9, 0, 9, 9) : new Thickness(18, 0, 18, 18);
        BottomBar.Padding = compact ? new Thickness(13, 4, 13, 5) : new Thickness(19, 8, 19, 10);
        BottomBar.CornerRadius = new CornerRadius(compact ? 24 : 31);
        Header.Margin = compact ? new Thickness(14, 7, 8, 0) : new Thickness(22, 14, 16, 0);
        Volume.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
        Volume.Width = wide ? 88 : 54;
        EpisodesButton.Visibility = entry.Items.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
        PreviousButton.Visibility = NextButton.Visibility =
            !compact && entry.Items.Count > 1 ? Visibility.Visible : Visibility.Collapsed;
        foreach (Button button in Transport.Children)
            button.Margin = new Thickness(wide ? 8 : compact ? 1 : 3.5, 0, wide ? 8 : compact ? 1 : 3.5, 0);
    }

    private void SetPlaying(bool playing)
    {
        PlaySymbol.Data = (Geometry)Resources[playing ? "PauseShape" : "PlayShape"];
        AutomationProperties.SetName(PlayButton, playing ? "暂停" : "播放");
    }

    private void ShowControls(bool visible)
    {
        visible &= !transportLocked;
        if (controlsShown == visible) return;
        controlsShown = visible;
        if (!visible) lastPointer = Mouse.GetPosition(Overlay);
        Overlay.Cursor = visible ? Cursors.Arrow : Cursors.None;
        foreach (UIElement bar in new UIElement[] { TopBar, BottomBar })
        {
            bar.IsHitTestVisible = visible;
            var from = bar.Opacity;
            bar.Opacity = visible ? 1 : 0;
            bar.BeginAnimation(OpacityProperty, SystemParameters.ClientAreaAnimation
                ? new DoubleAnimation(from, visible ? 1 : 0, TimeSpan.FromMilliseconds(150)) { FillBehavior = FillBehavior.Stop }
                : null);
        }
    }

    private void Skip(int seconds)
    {
        if (!Timeline.IsEnabled) return;
        Seek(position + seconds * 1000);
        Notify(Format(position));
    }

    private void BackClick(object sender, RoutedEventArgs e) => Skip(-library.SkipSeconds);
    private void ForwardClick(object sender, RoutedEventArgs e) => Skip(library.SkipSeconds);
    private void PreviousClick(object sender, RoutedEventArgs e)
    {
        if (Previous is { } previous) PlayEpisode(previous);
    }

    private void PositionMenu()
    {
        MenuPanel.Width = openMenu == SourceButton ? Math.Max(220, Math.Min(352, Overlay.ActualWidth - 40)) : 252;
        bool left = openMenu == SpeedButton || openMenu == TracksButton;
        bool above = openMenu == MoreButton || openMenu == SourceButton;
        double inset = Math.Max(18, (Overlay.ActualWidth - BottomBar.ActualWidth) / 2);
        MenuPanel.HorizontalAlignment = left ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        MenuPanel.VerticalAlignment = above ? VerticalAlignment.Top : VerticalAlignment.Bottom;
        MenuPanel.Margin = above ? new Thickness(8, mini ? 52 : 60, 16, 8) :
            new Thickness(left ? inset : 8, 8, left ? 8 : inset, mini ? 78 : 97);
    }

    private void NavigateOptions(bool forward)
    {
        var buttons = Options.Children.OfType<Button>().Where(b => b.IsEnabled && b.IsVisible).ToArray();
        if (buttons.Length == 0) return;
        int index = Array.FindIndex(buttons, b => b.IsKeyboardFocused);
        int next = index < 0 ? (forward ? 0 : buttons.Length - 1) :
            (index + (forward ? 1 : -1) + buttons.Length) % buttons.Length;
        buttons[next].Focus();
        buttons[next].BringIntoView();
    }

    private void ShowContextMenu(object sender, MouseButtonEventArgs e)
    {
        if (transportLocked) { e.Handled = true; return; }
        Reveal();
        MoreClick(MoreButton, e);
        e.Handled = true;
    }

    private void MoreClick(object sender, RoutedEventArgs e)
    {
        if (!ToggleMenu(sender)) return;
        Heading("播放选项");
        AddMediaOptions();
        AddTransportOptions();
        if (Timeline.IsEnabled) Option("从头播放（含片头）", false, () => Seek(0));
        if (!mini) Option(Topmost ? "取消窗口置顶" : "窗口置顶", Topmost, () => Topmost = !Topmost);
        Option(library.Resume ? "关闭断点续播" : "开启断点续播", false, () =>
        {
            library.Resume = !library.Resume;
            save();
        });
        Option(library.AutoNext ? "关闭自动连播" : "开启自动连播", false, () =>
        {
            library.AutoNext = !library.AutoNext;
            save();
        });
    }

    private void MiniClick(object sender, RoutedEventArgs e) => ToggleMini();

    // Reuse the current native video surface and candidate run. No media or position
    // transfer is needed when switching between a normal and a floating mini window.
    private void ToggleMini()
    {
        CancelTouch();
        HideMenu();
        if (fullscreen) ToggleFullscreen();
        StopTrials();
        if (!mini && Enhanced != null) RestoreOriginal("迷你播放使用原画");
        if (!mini)
        {
            previousState = WindowState;
            previousTopmost = Topmost;
            WindowState = WindowState.Normal;
            previousBounds = DesktopPlacement.Current(this);
            MinWidth = 400;
            MinHeight = 225;
            DesktopPlacement.MakeMini(this, previousBounds);
            Topmost = true;
        }
        else
        {
            Topmost = previousTopmost;
            WindowState = WindowState.Normal;
            // Apply the final rectangle before raising either constraint. Otherwise WPF
            // resizes the video surface three times while the input can be blocked.
            DesktopPlacement.Restore(this, previousBounds);
            MinWidth = 650;
            MinHeight = 366;
            WindowState = previousState;
        }
        mini = !mini;
        MiniArrow.RenderTransform = mini ? new RotateTransform(180, 6, 6) : Transform.Identity;
        MiniButton.ToolTip = mini ? "退出迷你置顶  P" : "迷你置顶  P";
        AutomationProperties.SetName(MiniButton, mini ? "退出迷你置顶" : "迷你置顶");
        MinimizeButton.Visibility = MaximizeButton.Visibility = mini ? Visibility.Collapsed : Visibility.Visible;
        Reveal();
    }
}
