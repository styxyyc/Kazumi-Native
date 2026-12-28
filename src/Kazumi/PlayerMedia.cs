using System.Windows;
using System.Windows.Controls;

namespace Kazumi;

public partial class PlayerWindow
{
    internal string DataRoot { get; init; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Kazumi.Native");
    internal bool FromStart { get; set; }
    private CancellationTokenSource? lineLookup;
    private bool AwayFromPlayer => RendererVisible || ExternalActive;
    private bool pauseAfterSwitch, pausedIntent, bufferingStatus, openSharingOnReady;
    private long waitDeadline, extendUntil, waitBegan;

    private void MediaMenu(string heading, Action fill)
    {
        HideMenu();
        if (!ToggleMenu(MoreButton)) return;
        Heading(heading);
        fill();
        Reveal();
    }

    private void AddMediaOptions()
    {
        if (entry.Show.Id != 0) Option("切换来源与线路…", false, ShowSources);
        if (sources.Trials.Count > 0) Option("查看试播结果…", false, ShowTrials);
        Option("弹幕…", false, DanmakuMenu);
        Option($"画面与画质    {VideoSize()}", false, ImageMenu);
        Option(SyncplayActive ? "一起看 · 已连接" : "共享与外部播放…", SyncplayActive, ShareMenu);
    }

    private void ShareMenu()
    {
        if (AwayFromPlayer) return;
        if (Enhanced != null)
        {
            openSharingOnReady = RestoreOriginal("共享播放使用原画");
            return;
        }
        if (SyncplayActive) { SyncplayMenu(); return; }
        MediaMenu("共享与外部播放", () =>
        {
            AddSyncplayOption();
            Option("DLNA 投屏…", false, ShowRenderer);
            AddExternalOption();
        });
    }

    private string VideoSize()
    {
        if (Enhanced is { } scale) return $"{scale.Plan.OutputWidth} × {scale.Plan.OutputHeight}";
        if (!ready || stopped || player == null) return "";
        if (chosen?.Source.Online == true && activeMedia != null)
        {
            // Adaptive playback retains old tracks. Size(0) may still describe
            // the first low-resolution segment after switching to a higher tier.
            var tracks = activeMedia.Tracks.Where(t => t.TrackType == LibVLCSharp.Shared.TrackType.Video &&
                t.Data.Video.Width > 0 && t.Data.Video.Height > 0).ToArray();
            if (tracks.Length > 1)
            {
                int selected = player.VideoTrack;
                foreach (var track in tracks)
                    if (selected >= 0 && track.Id == selected)
                        return $"{track.Data.Video.Width} × {track.Data.Video.Height}";
                if (tracks.Any(t => t.Data.Video.Width != tracks[0].Data.Video.Width ||
                                    t.Data.Video.Height != tracks[0].Data.Video.Height))
                    return library.MaxStreamHeight > 0 ? $"自适应 · 上限 {library.MaxStreamHeight}p" : "自适应 · 自动";
            }
        }
        uint w = 0, h = 0;
        player.Size(0, ref w, ref h);
        return w > 0 && h > 0 ? $"{w} × {h}" : "";
    }

    private void UpdateCrop()
    {
        if (Enhanced is { } scale)
        {
            scale.View.Stretch = library.FillVideo ? System.Windows.Media.Stretch.UniformToFill : System.Windows.Media.Stretch.Uniform;
            return;
        }
        if (!closing && player != null && ready && !stopped)
            player.CropGeometry = PlaybackImage.Crop(library.FillVideo, Video.ActualWidth, Video.ActualHeight) ?? "";
    }

    private void ImageMenu() => MediaMenu($"当前画面    {VideoSize()}", () =>
    {
        foreach (var fill in new[] { false, true })
            Option(fill ? "铺满窗口 · 裁剪边缘" : "适应窗口 · 保留全画面", library.FillVideo == fill, () =>
            {
                library.FillVideo = fill;
                UpdateCrop();
                save();
            });
        if (chosen?.Source.Online == false && !Path.GetExtension(chosen.Playable).Equals(".m3u8", StringComparison.OrdinalIgnoreCase))
            AddEnhancementOptions();
        if (chosen?.Source.Online != true) return;
        Heading("自适应流画质上限");
        foreach (int height in PlaybackImage.Heights)
            Option(PlaybackImage.HeightLabel(height), library.MaxStreamHeight == height, () =>
            {
                if (library.MaxStreamHeight == height) return;
                if (SyncplayActive) { Notify("请先退出一起看，再切换清晰度"); return; }
                library.MaxStreamHeight = height;
                save();
                if (ready && !stopped && chosen is { Source.Online: true } selected && player?.IsSeekable == true)
                    PlayEpisode(episode, selected.Source);
                else Notify("已保存，下次打开自适应流生效");
            });
    });

    private void ShowTrials() => MediaMenu("本集试播结果", () =>
    {
        foreach (var trial in sources.Trials.AsEnumerable().Reverse())
        {
            Heading(trial.Name);
            string text = trial.Result;
            if (trial.Sample is { } stats)
            {
                text += $"  ·  {stats.FirstFrameSeconds:0.00} 秒";
                if (stats.HasSample) text += $"  ·  {stats.DownloadBps / 1000000:0.0} Mbps";
            }
            Options.Children.Add(new TextBlock
            {
                Text = text, Foreground = System.Windows.Media.Brushes.White, TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(10,0,10,6), FontSize = 12
            });
        }
        Options.Children.Add(new TextBlock
        {
            Text = "按出画耗时和试播期间的估算带宽比较。实际播放速度会随网络变化。",
            Foreground = System.Windows.Media.Brushes.LightGray, TextWrapping = TextWrapping.Wrap, FontSize = 12,
            Margin = new Thickness(10,10,10,8)
        });
        Option("返回播放", false, () => { });
    });

    internal void ChooseSourceManually(PlaySource source)
    {
        if (closing) return;
        StopTrials();
        var selected = source with { AutoMatched = false };
        if (ready && !stopped && chosen != null && chosen.Source.SameAs(selected))
        {
            episode.Add(selected, true);
            chosen = chosen with { Source = selected };
            save();
            return;
        }
        PlayEpisode(episode, selected);
    }

    private void ShowSources()
    {
        CancelRecovery();
        if (openMenu == SourceButton) { HideMenu(); return; }
        if (!ToggleMenu(SourceButton)) return;
        Heading($"第 {episode.Number} 集 · 保留当前进度");
        if (chosen?.Source is { Online: true, Rule: { Manual: false, Number: > 0 } } selectedRoute &&
            ready && !stopped && sources.Automatic && library.ProbeSources)
        {
            Option(selectedRoute.CanProbe ? "保留当前线路，关闭本集试播" : "允许本集自动试播和换线", false, () =>
            {
                if (chosen == null || chosen.Source != selectedRoute) return;
                StopTrials();
                var updated = selectedRoute with { AutoMatched = !selectedRoute.CanProbe };
                episode.Add(updated, true);
                chosen = chosen with { Source = updated };
                save();
                Notify(updated.CanProbe ? "本集允许自动试播" : "本集保留指定线路");
            });
        }
        foreach (var source in episode.Sources)
        {
            bool selected = ready && !stopped && chosen?.Source.SameAs(source) == true;
            Option((selected ? "正在使用 · " : "") + source.Description, selected, () =>
            {
                if (!selected) ChooseSourceManually(source);
            });
        }
        foreach (var source in episode.Sources.Where(x => x.Rule != null).DistinctBy(x => (x.Rule!.Name, x.Rule.Key)))
            Option($"查找 {source.Rule!.Name} 的其他线路…", false, () => LoadLines(source));
        Option("回到详情添加来源…", false, Manual);
        Reveal();
    }

    private async void LoadLines(PlaySource source)
    {
        if (source.Rule is not { } rule) return;
        var client = SourceDiscovery.Enabled(library).FirstOrDefault(x => x.Name == rule.Name && x.Host == rule.Host);
        if (client == null) { Notify("对应规则已停用或变更"); return; }
        var current = episode;
        MediaMenu("正在核对线路…", () => Option("返回来源", false, ShowSources));
        using var lookup = new CancellationTokenSource();
        lineLookup = lookup;
        try
        {
            var lines = await client.EpisodesAsync(rule.Key, lookup.Token);
            if (closing || lineLookup != lookup || episode != current) return;
            var variants = PlaybackImage.OtherLines(source, lines, current.Number)
                .Where(s => !episode.Sources.Any(s.SameAs)).DistinctBy(s => s.Address).ToList();
            MediaMenu(variants.Count == 0 ? "没有其他可确认集号的线路" : $"可用线路 · 第 {current.Number} 集", () =>
            {
                foreach (var variant in variants)
                    Option(variant.Description, false, () => ChooseSourceManually(variant));
                Option("返回来源", false, ShowSources);
            });
        }
        catch (Exception e) when (SourceDiscovery.Recoverable(e))
        {
            if (!closing && lineLookup == lookup)
                MediaMenu("未能获取线路", () => Option("返回来源", false, ShowSources));
        }
        finally { if (lineLookup == lookup) lineLookup = null; }
    }

    private void ResetWait()
    {
        waitBegan = Now;
        waitDeadline = Now + (chosen?.Source.CanProbe == true ? 9500 : 25000);
        WaitDetail.Visibility = Visibility.Collapsed;
        extendUntil = 0;
        bufferingStatus = false;
        WaitLonger.Visibility = Visibility.Collapsed;
    }

    private void ShowWait()
    {
        if (run != null && Now - waitBegan > 1000)
        {
            WaitDetail.Text = player == null
                ? $"正在选源 · 最多再等 {(Math.Max(0, run.Remaining) + 999) / 1000} 秒"
                : $"等待画面 · 已用 {(Now - waitBegan) / 1000} 秒";
            WaitDetail.Visibility = Visibility.Visible;
        }
        if (player == null || Now - waitBegan < 5500) return;
        Message.Text = Now - waitBegan < 14000 ? "仍在等待首帧" : "此来源响应较慢，可以继续等待或换源";
        WaitLonger.Visibility = Visibility.Visible;
    }

    private void Buffering(long elapsed)
    {
        if (elapsed < 1100 || Now < extendUntil)
        {
            if (bufferingStatus) Status.Visibility = WaitLonger.Visibility = Visibility.Collapsed;
            bufferingStatus = false;
            return;
        }
        bufferingStatus = true;
        Toast.Visibility = Visibility.Collapsed;
        Message.Text = IsRecovering ? $"正在 {Format(position)} 试播备用源，原线路恢复后会取消"
            : $"正在缓冲 · {elapsed / 1000} 秒";
        Status.Visibility = WaitLonger.Visibility = Visibility.Visible;
    }

    private void WaitClick(object sender, RoutedEventArgs e)
    {
        CancelRecovery();
        waitBegan = Now;
        waitDeadline = extendUntil = Now + 30000;
        run?.Extend();
        WaitLonger.Visibility = Visibility.Collapsed;
        if (ready)
        {
            Buffering(0);
            Notify("继续等待当前来源 30 秒");
        }
        else Message.Text = "正在等待当前来源…";
    }
}
