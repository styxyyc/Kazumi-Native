using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Shell;
using System.Windows.Threading;
using LibVLCSharp.Shared;
using Brushes = System.Windows.Media.Brushes;

namespace Kazumi;

public partial class PlayerWindow : Window
{
    internal Action<Entry,Episode>? Checkpoint { get; init; }
    internal Func<Window,bool>? CanLeave { get; set; }
    internal bool IsPlayingEntry(Entry value,int number) => entry == value && episode.Number == number && !stopped;
    private readonly Entry entry;
    private readonly Library library;
    private readonly Action save;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    private readonly WindowChrome chrome;
    private readonly DesktopFrame desktop;
    private Episode episode;
    private LibVLC? engine;
    private MediaPlayer? player;
    internal MediaPlayer? CurrentPlayer => player;
    private Media? activeMedia;
    private SourcePlayback sources;
    private CandidateRun? run;
    private StreamChoice? chosen;
    private bool switching, triedAgain, closing, retryPlayback;
    private long resumeAt, resumeDuration, lastAdvance;
    private StallWatch stalls = new();
    internal Episode? ManualRequest { get; private set; }
    internal SourcePlayback Sources { get => sources; set => sources = value; }
    private long duration, position, lastSave, lastInput, toastUntil, seekUntil;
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
        desktop = new(this, WindowEdge, player: true);
        chrome = WindowChrome.GetWindowChrome(this);
        Width = Math.Min(Width, SystemParameters.WorkArea.Width * .92);
        Height = Math.Min(Height, SystemParameters.WorkArea.Height * .92);
        TitleLabel.Text = entry.Show.Title;
        Volume.Value = Math.Clamp(library.Volume, 0, 100);
        UpdateVolume();
        timer.Tick += Tick;
        InitializeTransport();
        InitializeTouch();
        // LibVLC owns the decoder and native video surface. Only the separate, transparent
        // WPF controls need software compositing. Resizing a layered GPU target can block
        // the dispatcher on a readback, especially while switching to or from mini mode.
        Overlay.Loaded += (_, _) =>
        {
            if (PresentationSource.FromVisual(Overlay) is HwndSource { CompositionTarget: { } target } host &&
                host != PresentationSource.FromVisual(this))
            {
                target.RenderMode = RenderMode.SoftwareOnly;
                desktop.AttachVideo(host);
            }
        };
        Video.SizeChanged += (_, _) =>
        {
            onlineSlot?.Fit();
            if (!desktop.Interactive) UpdateCrop();
        };
        desktop.InteractiveChanged += resizing =>
        {
            if (!resizing) { onlineSlot?.Fit(); UpdateCrop(); }
        };
    }

    private void WindowLoaded(object sender, RoutedEventArgs e)
    {
        StartSystemMedia();
        bool wasMinimized = WindowState == WindowState.Minimized;
        StateChanged += (_, _) =>
        {
            if (wasMinimized != (WindowState == WindowState.Minimized)) StopTrials();
            wasMinimized = WindowState == WindowState.Minimized;
            if (wasMinimized)
            {
                CancelTouch();
                LeaveSyncplay();
            }
            RefreshBackgroundPlayback();
            bool max = WindowState == WindowState.Maximized;
            MaximizeButton.Content = max ? "\uE923" : "\uE922";
            MaximizeButton.ToolTip = max ? "还原" : "最大化";
            System.Windows.Automation.AutomationProperties.SetName(MaximizeButton, max ? "还原" : "最大化");
        };
        timer.Start();
        PlayEpisode(episode);
    }

    private void PlayEpisode(Episode target, PlaySource? preferred = null, ScalePlan? enhancement = null)
    {
        CancelRecovery();
        blockedRoutes.Clear();
        recoveryAfter = 0;
        nextEnhancement = enhancement != null && chosen != null ? (enhancement, chosen.Playable) : null;
        openSharingOnReady = false;
        bool same = target == episode && (retryPlayback || preferred != null && (ready && !stopped || switching));
        retryPlayback = false;
        // A switch often follows Pause before the next UI tick. Snapshot the decoder's
        // final position, except while a seek is still reporting the old frame.
        CaptureNativePosition();
        long point = same && ready ? position : resumeAt;
        long previous = same && ready ? duration : resumeDuration;
        pauseAfterSwitch = same && (pauseAfterSwitch || pausedIntent || player?.State == VLCState.Paused);
        HideMenu();
        SaveProgress();
        ReleasePlayer();
        run?.Cancel();
        run = null;
        chosen = null;
        switching = same;
        if (!same) pausedIntent = false;
        triedAgain = false;
        resumeAt = same ? point : library.Resume && !FromStart ? target.Resume : 0;
        resumeDuration = same ? previous : resumeAt > 0 ? target.Duration : 0;
        episode = target;
        ResetTransport();
        StartDanmaku();
        RefreshEpisodeControls();
        TracksButton.IsEnabled = SpeedButton.IsEnabled = PlayButton.IsEnabled = Timeline.IsEnabled = false;
        position = duration = seekUntil = 0;
        lastSave = Now;
        ready = stopped = dragging = false;
        playingBeforeClick = null;
        UpdateClock();
        Reveal();
        Toast.Visibility = Retry.Visibility = Visibility.Collapsed;
        Message.Text = "正在打开视频";
        Status.Visibility = Visibility.Visible;
        ChooseSource.Visibility = entry.Show.Id == 0 ? Visibility.Collapsed : Visibility.Visible;
        run = new CandidateRun(sources, target, speed, text => { if (!closing) Message.Text = text; },
            preferred, resumeAt, resumeDuration, () => ForegroundTrials);
        Advance(run);
    }

    private async void Advance(CandidateRun pending, string? failure = null)
    {
        ReleasePlayer();
        stopped = false;
        chosen = null;
        ResetWait();
        Finding.Visibility = Preparing.Visibility = Visibility.Visible;
        Message.Text = failure == null ? "正在打开视频" : "正在尝试其他来源";
        Status.Visibility = Visibility.Visible;
        ChooseSource.Visibility = entry.Show.Id == 0 ? Visibility.Collapsed : Visibility.Visible;
        try
        {
            var option = await pending.NextAsync();
            if (pending != run || closing) return;
            if (option == null || (triedAgain && (!ForegroundTrials || !sources.AllowProbe(option.Source))))
            {
                EndSearch(failure ?? "没有找到可播放的线路，请切换来源或重试。");
                return;
            }
            chosen = option;
            await StartMediaAsync(option, pending);
        }
        catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException or NotSupportedException)
        {
            if (pending != run || closing) return;
            EndSearch(e is TimeoutException ? "选源超时，请切换来源或重试。" : "未能打开这个来源，请重新选择。");
        }
    }

    private void EndSearch(string message)
    {
        var pending = run;
        run = null;
        pending?.Cancel();
        stopped = true;
        if (switching) retryPlayback = true;
        ReleasePlayer();
        ShowRestart(message, "重试");
    }

    private async Task StartMediaAsync(StreamChoice choice, CandidateRun pending)
    {
        var target = episode;
        ResetWait();
        lastSave = lastAdvance = Now;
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
            if (engine == null)
            {
                var options = SubtitleEngineOptions();
                var created = await Task.Run(() => new LibVLC(options));
                if (closing || pending != run || !ReferenceEquals(chosen, choice))
                {
                    created.Dispose();
                    return;
                }
                engine = created;
                ResetWait();
            }
            player = new MediaPlayer(engine) { EnableKeyInput = false, EnableMouseInput = false };
            activeMedia = new Media(engine, new Uri(choice.Playable, UriKind.Absolute));
            if (library.MaxStreamHeight > 0) activeMedia.AddOption($":adaptive-maxheight={library.MaxStreamHeight}");
            PrepareSubtitles(activeMedia, target);
            ConnectVideo(player, activeMedia, choice);
            if (choice.Source.Online && player.Hwnd != 0)
            {
                onlineSlot = NativeVideoSlot.Create(player.Hwnd, player);
                onlineSlot?.Fit(true);
            }
            backgroundMuted = false;
            player.Volume = pauseAfterSwitch || PauseInBackground ? 0 : library.Volume;
            if (!player.Play(activeMedia)) Failed();
        }
        catch (Exception ex) when (ex is VLCException or DllNotFoundException or BadImageFormatException or UriFormatException)
        {
            if (!closing && pending == run && ReferenceEquals(chosen, choice))
                Failed("无法启动播放，请检查媒体地址和播放器组件。");
        }
    }

    // Keep native calls on the UI thread, outside libVLC callbacks. Stop joins the decoder threads.
    private void Tick(object? sender, EventArgs e)
    {
        RefreshBackgroundPlayback();
        RefreshSystemMedia();
        if (Now >= toastUntil) Toast.Visibility = Visibility.Collapsed;
        if (stopped || closing || RendererActive || ExternalActive) return;
        if (!ready)
        {
            // The decoder does not exist during discovery. Its first-frame watchdog
            // alone cannot bound a blocked address, a slow DNS answer or VLC startup.
            if (run is { Remaining: <= 0 })
            {
                EndSearch("等待播放超时，请切换来源或重试。");
                return;
            }
            ShowWait();
        }
        if (player == null) return;
        if (CheckEnhancedVideo()) return;
        var state = player.State;
        if (state == VLCState.Error || (ready && state == VLCState.Stopped) || (!ready && Now >= waitDeadline))
        {
            Failed();
            return;
        }
        onlineSlot?.Fit();
        if (ready && chosen?.Source.Online == true) CheckOnlineRecovery(state);
        if (state == VLCState.Ended)
        {
            if (!ready) { Failed(); return; }
            duration = Math.Max(duration, player.Length);
            if (duration > 0) position = duration;
            switching = retryPlayback = false;
            SaveProgress(ended: true);
            stopped = true;
            if (TransportEnded() && Next is { } next)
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
            if ((switching || chosen?.Source.CanProbe == true) && resumeAt > 0 && (!player.IsSeekable || !SourcePerformance.Compatible(resumeAt, duration, resumeDuration)))
            {
                Failed("备选视频时长不同，已保留原进度。");
                return;
            }
            if (chosen == null) return;
            retryPlayback = false;
            episode = sources.Commit(episode, chosen);
            RefreshEpisodeControls();
            ready = true;
            run?.Cancel();
            run = null;
            Preparing.Visibility = Finding.Visibility = WaitDetail.Visibility = Visibility.Collapsed;
            lastAdvance = Now;
            if (entry.Show.Id != 0) save();
            Status.Visibility = WaitLonger.Visibility = Visibility.Collapsed;
            TracksButton.IsEnabled = SpeedButton.IsEnabled = PlayButton.IsEnabled = true;
            if (pauseAfterSwitch && player.CanPause) player.SetPause(true);
            pauseAfterSwitch = false;
            player.Volume = PauseInBackground || backgroundMuted ? 0 : library.Volume;
            if (speed != 1) player.SetRate(speed);
            if (resumeAt > 0 && player.IsSeekable && (duration == 0 || resumeAt < duration))
            {
                Seek(resumeAt);
                Notify($"已续播至 {Format(position)}");
            }
            TransportReady();
            FromStart = false;
            UpdateCrop();
            RefreshBackgroundPlayback();
            if (player == null || stopped) return;
            if (openSharingOnReady)
            {
                openSharingOnReady = false;
                ShareMenu();
            }
        }
        ApplyTrackPreferences();
        var playbackState = player.State;
        bool playing = playbackState == VLCState.Playing;
        if (playbackState == VLCState.Paused && !pausedIntent) SaveProgress(capture: true);
        if (playbackState is VLCState.Playing or VLCState.Paused) pausedIntent = !playing;
        SetPlaying(playing);
        Timeline.IsEnabled = player.IsSeekable && duration > 0;
        if (!dragging)
        {
            if (Now >= seekUntil && player.Time >= 0) position = player.Time;
            UpdateClock();
            if (Now - lastSave >= 5000) SaveProgress(periodic:true);
        }
        UpdateDanmaku();
        if (TransportTick(playing)) return;
        if (playing && !dragging && contacts.Count == 0 && openMenu == null && Now - lastInput > 2800 &&
            !TopBar.IsMouseOver && !BottomBar.IsMouseOver)
        {
            ShowControls(false);
        }
        else if (!playing) Reveal();
    }

    private void CaptureNativePosition()
    {
        if (!ready || dragging || stopped || AwayFromPlayer || player == null || player.State is not (VLCState.Playing or VLCState.Paused)) return;
        long current = player.Time;
        if (current >= 0 && Now >= seekUntil) position = current;
    }

    private bool SaveProgress(bool ended = false, bool capture = false, bool periodic = false)
    {
        if (stopped || (!ready && !ended) || entry.Show.Id == 0) return false;
        lastSave = Now;
        if (capture && !ended) CaptureNativePosition();
        if (!ended && position < 250) return false;
        var previous = episode.Updated;
        entry.Record(episode, position, duration, ended);
        if (previous == episode.Updated) return false;
        if (periodic && Checkpoint != null) Checkpoint(entry,episode);
        else save();
        return true;
    }

    private void Failed(string? message = null)
    {
        CancelRecovery();
        if (RestoreOriginal("增强播放失败，正在恢复原画")) return;
        var hadPlayback = ready;
        if (!ready && switching) retryPlayback = true;
        SaveProgress();
        if (hadPlayback)
        {
            retryPlayback = switching = true;
            resumeAt = position;
            resumeDuration = duration;
            pauseAfterSwitch = player?.State == VLCState.Paused || pausedIntent;
        }
        stopped = true;
        message ??= chosen?.Source.Online == true ? "无法播放，请检查网络或更换来源。" : "无法解码视频，请检查文件是否完整。";
        bool retryAutomatic = hadPlayback && !triedAgain && ForegroundTrials && sources.AllowProbe(chosen?.Source);
        if (retryAutomatic)
        {
            triedAgain = true;
            run?.Cancel();
            // Never consume an already-queued explicit source after an automatic route fails mid-episode.
            run = new CandidateRun(sources, episode, speed, text => { if (!closing) Message.Text = text; },
                excluded: blockedRoutes.Append(chosen!.Source).ToArray());
        }
        if (run != null && (!hadPlayback || retryAutomatic))
        {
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
        TransportRecovery();
        ResetWait();
        HideMenu();
        Reveal();
        Toast.Visibility = Visibility.Collapsed;
        Timeline.IsEnabled = TracksButton.IsEnabled = SpeedButton.IsEnabled = false;
        SetPlaying(false);
        PlayButton.IsEnabled = true;
        Message.Text = text;
        Finding.Visibility = WaitDetail.Visibility = Visibility.Collapsed;
        Retry.Content = button;
        Retry.Visibility = Status.Visibility = Visibility.Visible;
    }

    private void ReleasePlayer()
    {
        CancelRecovery();
        LeaveSyncplay();
        CloseRenderer();
        CloseExternal();
        if (player == null) return;
        if (onlineSlot != null && activeMedia != null && engine != null)
        {
            Video.MediaPlayer = null;
            RetireSlot(onlineSlot, engine, player, activeMedia);
            onlineSlot = null;
            activeMedia = null;
            engine = null;
        }
        else
        {
            player.Stop();
            Video.MediaPlayer = null;
            player.Dispose();
        }
        ReleaseEnhancedVideo();
        player = null;
        activeMedia?.Dispose();
        activeMedia = null;
        ReleaseSubtitles();
    }

    private void Manual()
    {
        ManualRequest = episode;
        Close();
    }

    private void ChooseClick(object sender, RoutedEventArgs e)
    {
        if (!episode.HasSource && !ready) { Manual(); return; }
        ShowSources();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        if (e.Cancel) return;
        // Persist changed volume and timing settings even when the playhead has not moved.
        if (!SaveProgress(capture: true)) save();
        if (CanLeave?.Invoke(this) == false) { e.Cancel = true; ManualRequest = null; return; }
        closing = true;
        StopSystemMedia();
        HideMenu();
        CloseTransport();
        StopDanmaku();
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
        CancelRecovery();
        position = Math.Clamp(target, 0, duration > 0 ? duration : long.MaxValue);
        player.Time = position;
        TransportSeek(position);
        UpdateDanmaku();
        // Native position reports lag a seek by a few video frames.
        seekUntil = Now + 650;
        UpdateClock();
        SyncplayChanged(true);
    }

    private void StartSeek(object sender, MouseButtonEventArgs e)
    {
        if (!Timeline.IsEnabled) return;
        e.Handled = true;
        CancelRecovery();
        dragging = Timeline.CaptureMouse();
        if (dragging) Scrub(e);
    }

    private void Scrub(MouseEventArgs e)
    {
        double ratio = (e.GetPosition(Timeline).X - 10) / Math.Max(1, Timeline.ActualWidth - 20);
        Timeline.Value = duration * Math.Clamp(ratio, 0, 1);
        Clock.Text = Format((long)Timeline.Value);
        PreviewTransportSeek((long)Timeline.Value);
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
        EndTransportPreview();
        Seek((long)Timeline.Value);
    }

    private void TogglePlay()
    {
        if (stopped) { PlayEpisode(episode); return; }
        if (!ready || player == null) return;
        if (player.CanPause)
        {
            CancelRecovery();
            bool pause = player.IsPlaying || player.State == VLCState.Buffering && !pausedIntent;
            player.SetPause(pausedIntent = pause);
            if (pause) SaveProgress(capture: true);
            SyncplayChanged(false);
        }
        else Notify("此来源不支持暂停");
        Reveal();
    }

    private void UpdateVolume()
    {
        library.Volume = (int)Math.Round(Volume.Value);
        if (player != null) player.Volume = PauseInBackground || backgroundMuted ? 0 : library.Volume;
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
        CancelTouch();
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
        lineLookup?.Cancel();
        lineLookup = null;
        if (openMenu != null && !closing) Overlay.Focus();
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
        System.Windows.Automation.AutomationProperties.SetName(button, text);
        if (selected) System.Windows.Automation.AutomationProperties.SetItemStatus(button, "已选择");
        button.Click += (_, _) => { HideMenu(); action(); Reveal(); };
        Options.Children.Add(button);
        return button;
    }

    private void TracksClick(object sender, RoutedEventArgs e)
    {
        if (player == null || !ToggleMenu(sender)) return;
        FillTrackMenu();
    }

    private static string TrackName(string? name, string label) => string.IsNullOrWhiteSpace(name)
        ? label : name.StartsWith("Track ", StringComparison.Ordinal) ? label + name[5..] : name;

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

    private Point? lastPointer;
    private void PointerMoved(object sender, MouseEventArgs e)
    {
        // Layout and touch promotion can raise MouseMove without moving the mouse.
        if (e.StylusDevice?.TabletDevice.Type == TabletDeviceType.Touch) return;
        var point = e.GetPosition(Overlay);
        if (!dragging && (contacts.Count != 0 || lastPointer == point)) return;
        lastPointer = point;
        Reveal();
        if (dragging) Scrub(e);
    }

    private void VideoClick(object sender, MouseButtonEventArgs e)
    {
        if (e.StylusDevice?.TabletDevice.Type == TabletDeviceType.Touch) { e.Handled = true; return; }
        Overlay.Focus();
        if (openMenu != null) { HideMenu(); playingBeforeClick = null; }
        else if (e.ClickCount == 2)
        {
            // The first click already toggled playback. Keep the original state on a double click.
            if (playingBeforeClick.HasValue && player?.CanPause == true)
            {
                player.SetPause(pausedIntent = !playingBeforeClick.Value);
                SyncplayChanged(false);
            }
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
        CancelTouch();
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
        desktop.ApplyFrame(fullscreen);
        MinimizeButton.Visibility = MaximizeButton.Visibility = fullscreen ? Visibility.Collapsed : Visibility.Visible;
        FullSymbol.Data = (System.Windows.Media.Geometry)Resources[fullscreen ? "ExitFull" : "EnterFull"];
        FullButton.ToolTip = fullscreen ? "退出全屏  Esc" : "全屏  F";
        Reveal();
    }

    private void PlayerKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Handled) return;
        if (RendererVisible) { RendererKey(e); return; }
        if (ExternalActive) { e.Handled = true; return; }
        if (Keyboard.FocusedElement is TextBox && e.Key != Key.Escape) return;
        if (HandleTransportKey(e)) return;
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
            case Key.Left: case Key.Right: Skip(e.Key == Key.Right ? library.SkipSeconds : -library.SkipSeconds); break;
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
    }

    private void PlayClick(object sender, RoutedEventArgs e) => TogglePlay();
    private void RetryClick(object sender, RoutedEventArgs e) => PlayEpisode(episode);
    private void FullClick(object sender, RoutedEventArgs e) => ToggleFullscreen();
    private void NextClick(object sender, RoutedEventArgs e)
    {
        if (Next is { } next) PlayEpisode(next);
    }
}
