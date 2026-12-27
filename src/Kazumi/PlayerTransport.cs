using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Kazumi;

public partial class PlayerWindow
{
    private bool transportLocked, stopAfterCurrent, sleepAtEnd, transportStarted, overrideOutro;
    private long? sleepDeadline;
    private bool boosting;
    private Border countdownCard = null!;
    private TextBlock countdownText = null!;
    private Button unlockTransport = null!;

    private static TextBlock TransportText(string text, double size = 12) => new()
    {
        Text = text, FontFamily = new FontFamily("Microsoft YaHei UI"), FontSize = size,
        VerticalAlignment = VerticalAlignment.Center, Foreground = Brushes.White,
        TextTrimming = TextTrimming.CharacterEllipsis
    };

    private Button TransportButton(string text, Action action)
    {
        var button = new Button
        {
            Content = text, Style = (Style)Resources["PlayerButton"],
            Background = MenuSelection, Padding = new Thickness(9, 0, 9, 0),
            Margin = new Thickness(3, 0, 0, 0)
        };
        AutomationProperties.SetName(button, text);
        button.Click += (_, _) => action();
        return button;
    }

    private void InitializeTransport()
    {
        speed = library.DefaultSpeed;
        SpeedButton.Content = $"{speed:0.##}×";
        SetSkipLabels();
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        countdownText = TransportText("");
        countdownText.Margin = new Thickness(6, 0, 9, 0);
        row.Children.Add(countdownText);
        row.Children.Add(TransportButton("立即播放", AdvanceFromPrompt));
        row.Children.Add(TransportButton("取消", () =>
        {
            stopAfterCurrent = true;
            countdownCard.Visibility = Visibility.Collapsed;
            Notify("仅本集结束后停止连播");
        }));
        countdownCard = new Border
        {
            Child = row, HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Bottom, CornerRadius = new CornerRadius(18),
            Background = new SolidColorBrush(Color.FromArgb(228, 25, 34, 48)), Padding = new Thickness(8),
            Visibility = Visibility.Collapsed
        };
        Overlay.Children.Add(countdownCard);
        unlockTransport = TransportButton("解锁  ·  Esc", () => LockTransport(false));
        unlockTransport.Visibility = Visibility.Collapsed;
        unlockTransport.HorizontalAlignment = HorizontalAlignment.Right;
        unlockTransport.Background = new SolidColorBrush(Color.FromArgb(218, 24, 29, 41));
        unlockTransport.Margin = new Thickness(0, 0, 18, 0);
        Panel.SetZIndex(unlockTransport, 100);
        Overlay.Children.Add(unlockTransport);
        Overlay.PreviewMouseDown += (_, e) =>
        {
            if (transportLocked && !unlockTransport.IsMouseOver) e.Handled = true;
        };
        Overlay.PreviewMouseWheel += (_, e) => { if (transportLocked) e.Handled = true; };
        Overlay.PreviewKeyUp += ReleaseBoost;
        PreviewKeyUp += ReleaseBoost;
        if (Application.Current != null) Application.Current.Deactivated += EndBoost;
        InitializeSeekPreview();
    }

    private void ResetTransport()
    {
        CancelTouch();
        EndBoost();
        transportStarted = false;
        if (!switching) stopAfterCurrent = sleepAtEnd = overrideOutro = false;
        countdownCard.Visibility = Visibility.Collapsed;
        EndTransportPreview();
    }

    private PlaybackTiming Timing => entry.Show.Id == 0 ? new(duration, 0, 0) :
        new(duration, entry.IntroSeconds, entry.OutroSeconds);

    private void TransportReady()
    {
        var start = Timing.InitialPosition(resumeAt, FromStart, switching);
        if (!FromStart && !switching && resumeAt == 0 && start > 0 && player?.IsSeekable == true)
        {
            Seek(start);
            Notify($"已跳过片头 · {Format(start)}");
        }
        if (resumeAt > 0 && resumeAt >= Timing.Transition) overrideOutro = true;
        transportStarted = true;
    }

    private void TransportSeek(long target)
    {
        if (!transportStarted || switching && target == resumeAt) return;
        // An explicit seek into the credits is a request to watch them.
        overrideOutro = target >= Timing.Transition;
    }

    private bool CanAdvance => !SyncplayActive && library.AutoNext && !stopAfterCurrent && !sleepAtEnd &&
        entry.Show.Id != 0 && Next is { } next && (next.HasSource || sources.Automatic);

    private bool TransportTick(bool playing)
    {
        if (sleepDeadline.HasValue && Now >= sleepDeadline.Value)
        {
            sleepDeadline = null;
            LeaveSyncplay();
            if (playing) TogglePlay();
            EndBoost();
            SaveProgress();
            LockTransport(false);
            Reveal();
            Notify("定时暂停");
            return true;
        }
        if (boosting && !playing) EndBoost();
        var timing = Timing;
        bool advance = !dragging && !TouchSeeking && CanAdvance && !overrideOutro && openMenu == null;
        if (advance && playing && timing.Transition < duration && position >= timing.Transition)
        {
            AdvanceFromPrompt();
            return true;
        }
        var seconds = advance && !transportLocked ? timing.Countdown(position, boosting ? BoostRate : speed) : null;
        if (seconds is > 0 && Next is { } next)
        {
            countdownText.Text = $"{seconds} 秒后播放第 {next.Number} 集";
            countdownCard.Margin = new Thickness(0, 0, 14, controlsShown ? (mini ? 84 : 104) : 18);
            countdownCard.Visibility = Visibility.Visible;
        }
        else countdownCard.Visibility = Visibility.Collapsed;
        return false;
    }

    private void AdvanceFromPrompt()
    {
        if (!ready || stopped || !CanAdvance || Next is not { } next) return;
        SaveProgress(ended: true);
        stopped = true; // Don't overwrite the completion mark when PlayEpisode saves its outgoing item.
        PlayEpisode(next);
    }

    private bool TransportEnded()
    {
        bool advance = CanAdvance && (!sleepDeadline.HasValue || Now < sleepDeadline.Value);
        if (sleepDeadline.HasValue && Now >= sleepDeadline.Value) sleepDeadline = null;
        countdownCard.Visibility = Visibility.Collapsed;
        sleepAtEnd = false;
        EndBoost();
        EndTransportPreview();
        return advance;
    }

    private void TransportRecovery()
    {
        LeaveSyncplay();
        countdownCard.Visibility = Visibility.Collapsed;
        LockTransport(false);
        EndBoost();
        EndTransportPreview();
    }

    private void CloseTransport()
    {
        CancelTouch();
        if (Application.Current != null)
        {
            Application.Current.Deactivated -= EndBoost;
            Application.Current.Deactivated -= CancelTouch;
        }
        EndBoost();
        EndTransportPreview();
    }

    private void LockTransport(bool value)
    {
        if (transportLocked == value) return;
        CancelTouch();
        transportLocked = value;
        unlockTransport.Visibility = value ? Visibility.Visible : Visibility.Collapsed;
        if (value)
        {
            EndBoost();
            countdownCard.Visibility = Visibility.Collapsed;
            ShowControls(false);
            Overlay.Cursor = Cursors.Arrow;
            unlockTransport.Focus();
        }
        else
        {
            Overlay.Focus();
            Reveal();
        }
    }

    private float BoostRate => Math.Clamp(speed * 2, 2, 3);

    private bool HandleTransportKey(KeyEventArgs e)
    {
        if (transportLocked)
        {
            if (e.Key is Key.System) return false;
            if (e.Key is Key.Escape or Key.L or Key.Return or Key.Space && !e.IsRepeat)
                LockTransport(false);
            e.Handled = true;
            return true;
        }
        if (openMenu != null)
        {
            if (e.OriginalSource is TextBox && e.Key is not (Key.Escape or Key.Down or Key.Up))
                return true;
            return false;
        }
        if (e.Key == Key.L && !e.IsRepeat && ready && !stopped)
        {
            LockTransport(true);
            e.Handled = true;
            return true;
        }
        if (e.Key == Key.RightShift && !e.IsRepeat && TryBoost())
        {
            e.Handled = true;
            return true;
        }
        return false;
    }

    private bool TryBoost()
    {
        if (SyncplayActive || boosting || player?.IsPlaying != true || BoostRate <= speed || player.SetRate(BoostRate) != 0)
            return false;
        boosting = true;
        SpeedButton.Content = $"{BoostRate:0.##}×";
        Notify($"临时 {BoostRate:0.##}× · 松开恢复");
        return true;
    }

    private void ReleaseBoost(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.RightShift) EndBoost();
    }

    private void EndBoost(object? sender = null, EventArgs? e = null)
    {
        if (!boosting) return;
        boosting = false;
        player?.SetRate(speed);
        SpeedButton.Content = $"{speed:0.##}×";
    }

    private void SetSkipLabels()
    {
        int seconds = library.SkipSeconds;
        BackButton.Tag = ForwardButton.Tag = seconds;
        BackButton.ToolTip = $"快退 {seconds} 秒  ←";
        ForwardButton.ToolTip = $"快进 {seconds} 秒  →";
        AutomationProperties.SetName(BackButton, $"快退 {seconds} 秒");
        AutomationProperties.SetName(ForwardButton, $"快进 {seconds} 秒");
    }

    private void AddTransportOptions()
    {
        if (entry.Show.Id != 0 && ready && !stopped && duration > 0 && Timeline.IsEnabled)
            Option("片头与片尾…", false, TimingMenu);
        Option($"快进与快退 · {library.SkipSeconds} 秒", false, () =>
        {
            if (!ToggleMenu(MoreButton)) return;
            Heading("快进与快退");
            foreach (int seconds in new[] { 5, 10, 15, 30 })
                Option($"{seconds} 秒", seconds == library.SkipSeconds, () =>
                {
                    library.SkipSeconds = seconds;
                    SetSkipLabels();
                    save();
                });
        });
        string timerText = sleepAtEnd ? "本集结束" : sleepDeadline.HasValue
            ? Format(Math.Max(0, sleepDeadline.Value - Now)) : "关闭";
        Option($"定时暂停 · {timerText}", false, SleepMenu);
        if (ready && !stopped) Option("锁定控制    L", false, () => LockTransport(true));
    }

    private void SpeedClick(object sender, RoutedEventArgs e)
    {
        if (SyncplayActive) { SyncplayMenu(); return; }
        if (!ToggleMenu(sender)) return;
        EndBoost();
        Heading("播放速度 · 按住右 Shift 临时加速");
        foreach (float rate in PlaybackTiming.Speeds)
            Option($"{rate:0.##}×" + (rate == library.DefaultSpeed ? "    默认" : ""), rate == speed, () =>
            {
                if (player?.SetRate(rate) != 0) { Notify("此来源不支持倍速"); return; }
                speed = rate;
                SpeedButton.Content = $"{rate:0.##}×";
            });
        Option($"启动默认速度 · {library.DefaultSpeed:0.##}×", false, () =>
        {
            if (!ToggleMenu(SpeedButton)) return;
            Heading("下次打开播放器时使用");
            foreach (float rate in PlaybackTiming.Speeds)
                Option($"{rate:0.##}×", rate == library.DefaultSpeed, () => { library.DefaultSpeed = rate; save(); });
        });
    }

    private void SleepMenu()
    {
        if (!ToggleMenu(MoreButton)) return;
        Heading("定时暂停");
        Option("关闭", !sleepAtEnd && sleepDeadline == null, () => { sleepAtEnd = false; sleepDeadline = null; });
        Option("本集结束时", sleepAtEnd, () => { sleepAtEnd = true; sleepDeadline = null; });
        foreach (int minutes in new[] { 5, 10, 15, 20, 30, 45, 60, 90, 120 })
            Option($"{minutes} 分钟", false, () =>
            {
                sleepAtEnd = false;
                sleepDeadline = Now + minutes * 60000L;
                Notify($"将在 {minutes} 分钟后暂停");
            });
    }
}
