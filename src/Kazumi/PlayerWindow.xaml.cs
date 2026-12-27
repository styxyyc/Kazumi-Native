using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Shell;
using System.Windows.Threading;
using LibVLCSharp.Shared;
using Microsoft.Win32;
using Brushes = System.Windows.Media.Brushes;

namespace Kazumi;

public partial class PlayerWindow : Window
{
    internal Func<Window,bool>? CanLeave { get; set; }
    internal bool IsPlayingEntry(Entry value,int number) => entry == value && episode.Number == number && !stopped;
    private readonly Entry entry;
    private readonly Library library;
    private readonly Action save;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private readonly WindowChrome chrome;
    private Episode episode;
    private LibVLC? engine;
    private MediaPlayer? player;
    private Media? activeMedia;
    private SourcePlayback sources;
    private CandidateRun? run;
    private StreamChoice? chosen;
    private bool switching, triedAgain, closing;
    private long resumeAt, resumeDuration, lastAdvance;
    private StallWatch stalls = new();
    internal Episode? ManualRequest { get; private set; }
    internal SourcePlayback Sources { get => sources; set => sources = value; }
    private long duration, position, openedAt, lastSave, lastInput, toastUntil, seekUntil;
    private bool ready, stopped, dragging, fullscreen;
    private bool? playingBeforeClick;
    private int restoreVolume = 65;
    private float speed = 1;
    private WindowState beforeFull;
    private Button? openMenu;

    private static long Now => Environment.TickCount64;
    private Episode? Next => entry.Items.FirstOrDefault(item => item.Number == episode.Number + 1);

    public PlayerWindow(Entry entry, Episode episode, Library library, Action save)
    {
        this.entry = entry;
        this.episode = episode;
        this.library = library;
        this.save = save;
        sources = new SourcePlayback(library, entry, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Kazumi.Native"));
        InitializeComponent();
        chrome = WindowChrome.GetWindowChrome(this);
        Width = Math.Min(Width, SystemParameters.WorkArea.Width * .92);
        Height = Math.Min(Height, SystemParameters.WorkArea.Height * .92);
        TitleLabel.Text = entry.Show.Title;
        Volume.Value = Math.Clamp(library.Volume, 0, 100);
        UpdateVolume();
        timer.Tick += Tick;
    }

    private void WindowLoaded(object sender, RoutedEventArgs e)
    {
        timer.Start();
        PlayEpisode(episode);
    }

    private void PlayEpisode(Episode target)
    {
        HideMenu();
        SaveProgress();
        ReleasePlayer();
        run?.Cancel();
        run = null;
        chosen = null;
        switching = triedAgain = false;
        resumeAt = library.Resume ? target.Resume : 0;
        resumeDuration = 0;
        episode = target;
        RefreshEpisodeControls();
        TracksButton.IsEnabled = SpeedButton.IsEnabled = PlayButton.IsEnabled = Timeline.IsEnabled = false;
        position = duration = seekUntil = 0;
        openedAt = lastSave = Now;
        ready = stopped = dragging = false;
        playingBeforeClick = null;
        UpdateClock();
        Reveal();
        Toast.Visibility = Retry.Visibility = Visibility.Collapsed;
        Message.Text = "正在打开视频";
        Status.Visibility = Visibility.Visible;
        ChooseSource.Visibility = entry.Show.Id == 0 ? Visibility.Collapsed : Visibility.Visible;
        run = new CandidateRun(sources, target, speed, text => { if (!closing) Message.Text = text; });
        Advance(run);
    }

    private async void Advance(CandidateRun pending, string? failure = null)
    {
        ReleasePlayer();
        Message.Text = failure == null ? "正在打开视频" : "正在尝试其他来源";
        Status.Visibility = Visibility.Visible;
        ChooseSource.Visibility = entry.Show.Id == 0 ? Visibility.Collapsed : Visibility.Visible;
        try
        {
            var option = await pending.NextAsync();
            if (pending != run || closing) return;
            if (option == null)
            {
                stopped = true;
                if (!episode.HasSource && !switching) { Manual(); return; }
                ShowRestart(failure ?? "没有可用的来源，请重新选择。", "重试");
                return;
            }
            chosen = option;
            StartMedia(option);
        }
        catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException or NotSupportedException)
        {
            if (pending != run || closing) return;
            stopped = true;
            ShowRestart("未能打开这个来源，请重新选择。", "重试");
        }
    }

    private void StartMedia(StreamChoice choice)
    {
        var target = episode;
        openedAt = lastSave = lastAdvance = Now;
        position = duration = seekUntil = 0;
        stalls = new();
        ready = stopped = dragging = false;
        Message.Text = choice.Source.Rule is { } r ? $"正在打开 {r.Name} · {r.Line}" : "正在打开视频";
        if (!choice.Source.Online && !File.Exists(choice.Playable))
        {
            Failed("找不到视频文件，请检查原文件的位置。");
            return;
        }
        try
        {
            engine ??= new LibVLC("--no-video-title-show", "--no-sub-autodetect-file", "--no-osd");
            player = new MediaPlayer(engine) { EnableKeyInput = false, EnableMouseInput = false };
            Video.MediaPlayer = player;
            activeMedia = new Media(engine, new Uri(choice.Playable, UriKind.Absolute));
            if (File.Exists(target.Subtitle))
                activeMedia.AddSlave(MediaSlaveType.Subtitle, 4, new Uri(target.Subtitle));
            player.Volume = library.Volume;
            if (!player.Play(activeMedia)) Failed();
        }
        catch (Exception ex) when (ex is VLCException or DllNotFoundException or BadImageFormatException or UriFormatException)
        {
            Failed("无法启动播放，请检查媒体地址和播放器组件。");
        }
    }

    // Keep native calls on the UI thread, outside libVLC callbacks. Stop joins the decoder threads.
    private void Tick(object? sender, EventArgs e)
    {
        if (Now >= toastUntil) Toast.Visibility = Visibility.Collapsed;
        if (player == null || stopped) return;
        var state = player.State;
        if (state == VLCState.Error || (ready && state == VLCState.Stopped) || (!ready && Now - openedAt > 25000))
        {
            Failed();
            return;
        }
        if (ready && chosen?.Source.Online == true && !dragging && Now >= seekUntil)
        {
            if (state == VLCState.Paused || player.Time != position) lastAdvance = Now;
            bool buffering = state == VLCState.Buffering || (state == VLCState.Playing && Now - lastAdvance > 900);
            if (stalls.Observe(buffering, Now) && !triedAgain && (episode.Sources.Count > 1 || chosen?.Source.Rule != null) && library.ProbeSources)
            {
                Failed("网络长时间缓冲，正在尝试其他来源。");
                return;
            }
            if (stalls.Waiting(Now) > 1100) Notify("正在缓冲…");
        }
        if (state == VLCState.Ended)
        {
            if (!ready) { Failed(); return; }
            duration = Math.Max(duration, player.Length);
            if (duration > 0) position = duration;
            SaveProgress(ended: true);
            stopped = true;
            if (library.AutoNext && Next is { } next)
                PlayEpisode(next);
            else
            {
                UpdateClock();
                ShowRestart("本集已播完", "重新播放");
            }
            return;
        }
        if (state is not (VLCState.Playing or VLCState.Paused)) return;
        if (player.Length > 0) duration = player.Length;
        if (!ready)
        {
            if (activeMedia == null || activeMedia.Statistics.DecodedVideo <= 0 && (player.VoutCount == 0 || player.Time <= 0)) return;
            if (switching && resumeAt > 0 && (!player.IsSeekable || !SourcePerformance.Compatible(resumeAt, duration, resumeDuration)))
            {
                Failed("备选视频时长不同，已保留原进度。");
                return;
            }
            if (chosen == null) return;
            episode = sources.Commit(episode, chosen);
            RefreshEpisodeControls();
            ready = true;
            lastAdvance = Now;
            if (entry.Show.Id != 0) save();
            Status.Visibility = Visibility.Collapsed;
            TracksButton.IsEnabled = SpeedButton.IsEnabled = PlayButton.IsEnabled = true;
            player.Volume = library.Volume;
            if (speed != 1) player.SetRate(speed);
            if (resumeAt > 0 && player.IsSeekable && (duration == 0 || resumeAt < duration))
            {
                Seek(resumeAt);
                Notify($"已续播至 {Format(position)}");
            }
        }
        bool playing = state == VLCState.Playing;
        SetPlaying(playing);
        Timeline.IsEnabled = player.IsSeekable && duration > 0;
        if (!dragging)
        {
            if (Now >= seekUntil && player.Time >= 0) position = player.Time;
            UpdateClock();
            if (Now - lastSave >= 5000) SaveProgress();
        }
        if (playing && !dragging && openMenu == null && Now - lastInput > 2800 &&
            !TopBar.IsMouseOver && !BottomBar.IsMouseOver)
        {
            ShowControls(false);
        }
        else if (!playing) Reveal();
    }

    private void SaveProgress(bool ended = false)
    {
        if (stopped || (!ready && !ended) || entry.Show.Id == 0) return;
        lastSave = Now;
        entry.Record(episode, position, duration, ended);
        save();
    }

    private void Failed(string? message = null)
    {
        var hadPlayback = ready;
        SaveProgress();
        stopped = true;
        message ??= chosen?.Source.Online == true ? "无法播放，请检查网络或更换来源。" : "无法解码视频，请检查文件是否完整。";
        if (run != null && (!hadPlayback || (chosen?.Source.Online == true && !triedAgain && library.ProbeSources)))
        {
            if (hadPlayback)
            {
                switching = triedAgain = true;
                resumeAt = position;
                resumeDuration = duration;
            }
            ready = false;
            var next = run;
            Dispatcher.InvokeAsync(() => { if (!closing && next == run) Advance(next, message); });
            return;
        }
        ReleasePlayer();
        ShowRestart(message, "重试");
    }

    private void ShowRestart(string text, string button)
    {
        HideMenu();
        Reveal();
        Toast.Visibility = Visibility.Collapsed;
        Timeline.IsEnabled = TracksButton.IsEnabled = SpeedButton.IsEnabled = false;
        SetPlaying(false);
        PlayButton.IsEnabled = true;
        Message.Text = text;
        Retry.Content = button;
        Retry.Visibility = Status.Visibility = Visibility.Visible;
    }

    private void ReleasePlayer()
    {
        if (player == null) return;
        player.Stop();
        Video.MediaPlayer = null;
        player.Dispose();
        player = null;
        activeMedia?.Dispose();
        activeMedia = null;
    }

    private void Manual()
    {
        ManualRequest = episode;
        Close();
    }

    private void ChooseClick(object sender, RoutedEventArgs e) => Manual();

    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        if (e.Cancel) return;
        SaveProgress();
        // Volume is a global setting, even for the bundled sample.
        if (entry.Show.Id == 0 || !ready || stopped) save();
        if (CanLeave?.Invoke(this) == false) { e.Cancel = true; ManualRequest = null; return; }
        closing = true;
        run?.Cancel();
        timer.Stop();
        timer.Tick -= Tick;
        ReleasePlayer();
        Video.Dispose();
        engine?.Dispose();
    }

    private static string Format(long value)
    {
        var time = TimeSpan.FromMilliseconds(Math.Max(0, value));
        return time.TotalHours >= 1 ? $"{(int)time.TotalHours}:{time:mm\\:ss}" : time.ToString(@"m\:ss");
    }

    private void UpdateClock()
    {
        Timeline.Maximum = Math.Max(1, duration);
        Timeline.Value = position;
        Clock.Text = Format(position);
        TotalClock.Text = duration > 0 ? Format(duration) : "--:--";
    }

    private void Seek(long target)
    {
        if (!ready || stopped || player?.IsSeekable != true) return;
        position = Math.Clamp(target, 0, duration > 0 ? duration : long.MaxValue);
        player.Time = position;
        // Native position reports lag a seek by a few video frames.
        seekUntil = Now + 650;
        UpdateClock();
    }

    private void StartSeek(object sender, MouseButtonEventArgs e)
    {
        if (!Timeline.IsEnabled) return;
        e.Handled = true;
        dragging = Timeline.CaptureMouse();
        if (dragging) Scrub(e);
    }

    private void Scrub(MouseEventArgs e)
    {
        double ratio = (e.GetPosition(Timeline).X - 10) / Math.Max(1, Timeline.ActualWidth - 20);
        Timeline.Value = duration * Math.Clamp(ratio, 0, 1);
        Clock.Text = Format((long)Timeline.Value);
    }

    private void EndSeek(object sender, MouseButtonEventArgs e)
    {
        if (!dragging) return;
        e.Handled = true;
        Scrub(e);
        Timeline.ReleaseMouseCapture();
    }

    private void SeekCaptureLost(object sender, MouseEventArgs e)
    {
        if (!dragging) return;
        dragging = false;
        Seek((long)Timeline.Value);
    }

    private void TogglePlay()
    {
        if (stopped) { PlayEpisode(episode); return; }
        if (!ready || player == null) return;
        if (player.CanPause) player.SetPause(player.IsPlaying);
        else Notify("此来源不支持暂停");
        Reveal();
    }

    private void UpdateVolume()
    {
        library.Volume = (int)Math.Round(Volume.Value);
        if (player != null) player.Volume = library.Volume;
        SoundWave.Visibility = library.Volume == 0 ? Visibility.Hidden : Visibility.Visible;
        SoundOff.Visibility = library.Volume == 0 ? Visibility.Visible : Visibility.Hidden;
        SoundButton.ToolTip = library.Volume == 0 ? "取消静音  M" : "静音  M";
        Volume.ToolTip = $"音量 {library.Volume}%";
    }

    private void VolumeChanged(object sender, RoutedPropertyChangedEventArgs<double> e) => UpdateVolume();

    private void SoundClick(object sender, RoutedEventArgs e)
    {
        if (library.Volume == 0) Volume.Value = restoreVolume;
        else { restoreVolume = library.Volume; Volume.Value = 0; }
    }

    private void VolumeWheel(object sender, MouseWheelEventArgs e)
    {
        if (!MenuPanel.IsMouseOver) AdjustVolume(Math.Sign(e.Delta) * 5);
    }

    private void AdjustVolume(int delta)
    {
        Volume.Value = Math.Clamp(library.Volume + delta, 0, 100);
        Notify($"音量 {library.Volume}%");
    }

    private bool ToggleMenu(object sender)
    {
        var previous = openMenu;
        HideMenu();
        if (previous == sender) return false;
        openMenu = (Button)sender;
        openMenu.Background = MenuSelection;
        PositionMenu();
        MenuPanel.Visibility = Visibility.Visible;
        MenuScroll.ScrollToTop();
        return true;
    }

    private void HideMenu()
    {
        if (openMenu != null) Overlay.Focus();
        openMenu?.ClearValue(BackgroundProperty);
        openMenu = null;
        MenuPanel.Visibility = Visibility.Collapsed;
        Options.Children.Clear();
    }

    private void Heading(string title) => Options.Children.Add(new TextBlock
    {
        Text = title, Foreground = Brushes.LightGray, FontSize = 12, Margin = new Thickness(10, 8, 0, 7)
    });

    private Button Option(string text, bool selected, Action action)
    {
        var button = new Button
        {
            Style = (Style)Resources["PlayerButton"],
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Foreground = Brushes.White,
            Background = selected ? MenuSelection : Brushes.Transparent,
            Content = new TextBlock { Text = text, Foreground = Brushes.White, TextTrimming = TextTrimming.CharacterEllipsis },
            ToolTip = text
        };
        button.Click += (_, _) => { HideMenu(); action(); Reveal(); };
        Options.Children.Add(button);
        return button;
    }

    private void EpisodesClick(object sender, RoutedEventArgs e)
    {
        if (!ToggleMenu(sender)) return;
        Heading($"选集    共 {entry.Items.Count} 集");
        foreach (var item in entry.Items)
        {
            var current = item == episode;
            var row = Option($"{item.Number:00}     {item.Name}", current, () => { if (!current) PlayEpisode(item); });
            if (current) row.Loaded += (_, _) => row.BringIntoView();
        }
    }

    private void SpeedClick(object sender, RoutedEventArgs e)
    {
        if (!ToggleMenu(sender)) return;
        Heading("播放速度");
        foreach (var rate in new[] { .5f, .75f, 1f, 1.25f, 1.5f, 1.75f, 2f })
            Option($"{rate:0.##}×", rate == speed, () =>
            {
                if (player?.SetRate(rate) != 0) { Notify("此来源不支持倍速"); return; }
                speed = rate;
                SpeedButton.Content = $"{rate:0.##}×";
            });
    }

    private void TracksClick(object sender, RoutedEventArgs e)
    {
        if (player == null || !ToggleMenu(sender)) return;
        Heading("字幕");
        Option("关闭字幕", player.Spu < 0, () => player.SetSpu(-1));
        foreach (var track in player.SpuDescription.Where(t => t.Id >= 0))
            Option(TrackName(track.Name, "字幕"), player.Spu == track.Id, () => player.SetSpu(track.Id));
        Option("载入本地字幕…", false, AddSubtitle);
        Heading("音轨");
        var audio = player.AudioTrackDescription.Where(t => t.Id >= 0).ToArray();
        if (audio.Length == 0) Heading("当前视频没有音轨");
        foreach (var track in audio)
            Option(TrackName(track.Name, "音轨"), player.AudioTrack == track.Id, () => player.SetAudioTrack(track.Id));
    }

    private static string TrackName(string? name, string label) => string.IsNullOrWhiteSpace(name)
        ? label : name.StartsWith("Track ", StringComparison.Ordinal) ? label + name[5..] : name;

    private void AddSubtitle()
    {
        var dialog = new OpenFileDialog
        {
            Title = "载入本地字幕",
            Filter = "字幕文件|*.srt;*.ass;*.ssa;*.vtt",
            CheckFileExists = true
        };
        var target = episode;
        if (dialog.ShowDialog(this) != true || target != episode || stopped) return;
        if (player?.AddSlave(MediaSlaveType.Subtitle, new Uri(dialog.FileName).AbsoluteUri, true) != true)
            Notify("字幕载入失败");
        else Notify("已载入字幕");
    }

    private void Reveal()
    {
        lastInput = Now;
        ShowControls(true);
    }

    private void Notify(string text)
    {
        if (Status.IsVisible) return;
        ToastLabel.Text = text;
        toastUntil = Now + 1450;
        Toast.Visibility = Visibility.Visible;
    }

    private void PointerMoved(object sender, MouseEventArgs e)
    {
        Reveal();
        if (dragging) Scrub(e);
    }

    private void VideoClick(object sender, MouseButtonEventArgs e)
    {
        Overlay.Focus();
        if (openMenu != null) { HideMenu(); playingBeforeClick = null; }
        else if (e.ClickCount == 2)
        {
            // The first click already toggled playback. Keep the original state on a double click.
            if (playingBeforeClick.HasValue && player?.CanPause == true)
                player.SetPause(!playingBeforeClick.Value);
            ToggleFullscreen();
        }
        else
        {
            playingBeforeClick = ready && !stopped ? player?.IsPlaying : null;
            TogglePlay();
        }
    }

    private void ToggleFullscreen()
    {
        HideMenu();
        if (mini) ToggleMini();
        if (!fullscreen)
        {
            beforeFull = WindowState;
            WindowState = WindowState.Normal;
            WindowChrome.SetWindowChrome(this, null);
            ResizeMode = ResizeMode.NoResize;
            WindowState = WindowState.Maximized;
        }
        else
        {
            WindowState = WindowState.Normal;
            ResizeMode = ResizeMode.CanResize;
            WindowChrome.SetWindowChrome(this, chrome);
            WindowState = beforeFull;
        }
        fullscreen = !fullscreen;
        Frame.Padding = fullscreen ? new Thickness(0) : new Thickness(5, 3, 5, 3);
        MinimizeButton.Visibility = MaximizeButton.Visibility = fullscreen ? Visibility.Collapsed : Visibility.Visible;
        FullSymbol.Data = (System.Windows.Media.Geometry)Resources[fullscreen ? "ExitFull" : "EnterFull"];
        FullButton.ToolTip = fullscreen ? "退出全屏  Esc" : "全屏  F";
        Reveal();
    }

    private void PlayerKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Handled) return;
        if (openMenu != null)
        {
            if (e.Key == Key.Escape) HideMenu();
            else if (e.Key is Key.Up or Key.Down) NavigateOptions(e.Key == Key.Down);
            else return;
            e.Handled = true;
            return;
        }
        switch (e.Key)
        {
            case Key.Space: if (!e.IsRepeat) TogglePlay(); break;
            case Key.Left: case Key.Right: Skip(e.Key == Key.Right ? 10 : -10); break;
            case Key.Up: case Key.Down: AdjustVolume(e.Key == Key.Up ? 5 : -5); break;
            case Key.F: if (!e.IsRepeat) ToggleFullscreen(); break;
            case Key.M: if (!e.IsRepeat) SoundClick(sender, e); break;
            case Key.P: if (!e.IsRepeat) ToggleMini(); break;
            case Key.PageUp: if (!e.IsRepeat) PreviousClick(sender, e); break;
            case Key.PageDown: if (!e.IsRepeat) NextClick(sender, e); break;
            case Key.Escape:
                if (e.IsRepeat) break;
                if (fullscreen) ToggleFullscreen();
                else if (mini) ToggleMini();
                else Close();
                break;
            default: return;
        }
        e.Handled = true;
        Reveal();
    }

    private void TitleDrag(object sender, MouseButtonEventArgs e)
    {
        if (fullscreen) return;
        if (e.ClickCount == 2 && mini) ToggleMini();
        else if (e.ClickCount == 2) MaximizeClick(sender, e);
        else if (e.LeftButton == MouseButtonState.Pressed) DragMove();
    }

    private void CloseClick(object sender, RoutedEventArgs e) => Close();
    private void MinimizeClick(object sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;
    private void MaximizeClick(object sender, RoutedEventArgs e)
    {
        WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
        MaximizeButton.Content = WindowState == WindowState.Maximized ? "\uE923" : "\uE922";
        MaximizeButton.ToolTip = WindowState == WindowState.Maximized ? "还原" : "最大化";
    }

    private void PlayClick(object sender, RoutedEventArgs e) => TogglePlay();
    private void RetryClick(object sender, RoutedEventArgs e) => PlayEpisode(episode);
    private void FullClick(object sender, RoutedEventArgs e) => ToggleFullscreen();
    private void NextClick(object sender, RoutedEventArgs e)
    {
        if (Next is { } next) PlayEpisode(next);
    }
}
