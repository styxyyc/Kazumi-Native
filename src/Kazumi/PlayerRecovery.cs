using LibVLCSharp.Shared;
using System.Diagnostics;
using System.Globalization;
using System.Windows;

namespace Kazumi;

public partial class PlayerWindow
{
    private NativeVideoSlot? onlineSlot;
    private CancellationTokenSource? recoveryWork;
    private long recoveryAfter;
    private int retiringSlots;
    private readonly List<PlaySource> blockedRoutes = [];
    internal bool IsRecovering => recoveryWork != null;
    private bool CanRecover => ForegroundTrials && sources.AllowProbe(chosen?.Source) &&
        !stopped && ready && onlineSlot != null && !pausedIntent && !dragging && !TouchSeeking &&
        Now >= seekUntil && Now >= extendUntil && player?.IsSeekable == true && position >= 0 && duration - position > 2200;

    private async void RetireSlot(NativeVideoSlot slot, LibVLC owner, MediaPlayer old, Media media)
    {
        retiringSlots++;
        try { await slot.RetireAsync(owner, old, media); }
        finally { retiringSlots--; }
    }

    private void CancelRecovery()
    {
        var work = recoveryWork;
        recoveryWork = null;
        if (work == null) return;
        work.Cancel();
        recoveryAfter = Now + 6000;
    }

    // VLC may report Playing even when a segment is unavailable. Drive the watchdog on wall time.
    private void CheckOnlineRecovery(VLCState state)
    {
        if (player == null) return;
        // Time spent in a floating window, minimized, or on another device is not evidence
        // that a visible primary stream is still stalled when the user returns.
        bool sampling = !mini && WindowState != WindowState.Minimized && !AwayFromPlayer &&
            !SyncplayActive && !dragging && !TouchSeeking && Now >= seekUntil && !pausedIntent &&
            state is VLCState.Buffering or VLCState.Playing;
        if (!sampling || player.Time != position && player.Time >= 0) lastAdvance = Now;
        bool waiting = sampling && (state == VLCState.Buffering || Now - lastAdvance > 900);
        bool sustained = stalls.Observe(waiting, Now);
        if (!waiting || !CanRecover) CancelRecovery();
        else if (sustained && !IsRecovering && Now >= recoveryAfter && retiringSlots < 3)
            TryRecovery();
        Buffering(stalls.Waiting(Now));
    }

    private bool StillStalled(CancellationTokenSource work, StreamChoice original, long target)
    {
        if (work.IsCancellationRequested || recoveryWork != work || !ReferenceEquals(chosen, original) ||
            !CanRecover || player == null || player.State is not (VLCState.Playing or VLCState.Buffering)) return false;
        var now = player.Time;
        return Math.Abs(position - target) < 200 && (now < 0 || Math.Abs(now - target) < 200);
    }

    private async void TryRecovery()
    {
        if (chosen == null || player == null || onlineSlot == null || recoveryWork != null) return;
        var original = chosen;
        long target = position, previousDuration = duration;
        var host = onlineSlot.Parent;
        using var work = new CancellationTokenSource(TimeSpan.FromSeconds(14));
        recoveryWork = work;
        var excluded = blockedRoutes.Append(original.Source).ToArray();
        int attempt = 0;
        try
        {
            await foreach (var backup in sources.Options(episode, speed, _ => { }, null, work.Token, excluded))
            {
                if (!StillStalled(work, original, target) || attempt >= 3 || retiringSlots >= 3) break;
                if (!sources.AllowProbe(backup.Source) || backup.Playable == original.Playable || excluded.Any(s => RecoveryGate.SameRoute(s, backup.Source))) continue;
                if (!backup.Source.Online && !File.Exists(backup.Playable)) continue;
                attempt++;
                if (await TryReplacement(work, original, backup, target, previousDuration, host)) return;
            }
        }
        catch (Exception e) when (SourceDiscovery.Recoverable(e) || e is InvalidOperationException or
            NotSupportedException or VLCException or UriFormatException or OperationCanceledException) { }
        finally
        {
            if (recoveryWork == work)
            {
                recoveryWork = null;
                // An unrecoverable stream must not cause an endless loop of new preview requests.
                recoveryAfter = Now + 30000;
                if (!closing && bufferingStatus) Buffering(stalls.Waiting(Now));
            }
        }
    }

    private async Task<bool> TryReplacement(CancellationTokenSource work, StreamChoice original, StreamChoice backup,
        long target, long previousDuration, nint host)
    {
        LibVLC? owner = null;
        Media? media = null;
        MediaPlayer? spare = null;
        NativeVideoSlot? slot = null;
        float cache = 100;
        void OnBuffering(object? sender, MediaPlayerBufferingEventArgs args) => Volatile.Write(ref cache, args.Cache);
        var clock = Stopwatch.StartNew();
        SourcePerformance? sample = null;
        string result = "未能稳定出画";
        bool accepted = false;
        try
        {
            var options = SubtitleEngineOptions();
            owner = await Task.Run(() => new LibVLC(options), work.Token);
            work.Token.ThrowIfCancellationRequested();
            media = new Media(owner, new Uri(backup.Playable, UriKind.Absolute));
            if (library.MaxStreamHeight > 0) media.AddOption($":adaptive-maxheight={library.MaxStreamHeight}");
            bool subtitles = AttachSavedSubtitle(media, episode);
            long start = RecoveryGate.StartAt(target);
            if (start > 0) media.AddOption(":start-time=" + (start / 1000d).ToString("F3", CultureInfo.InvariantCulture));
            spare = new MediaPlayer(owner) { EnableKeyInput = false, EnableMouseInput = false };
            slot = NativeVideoSlot.Create(host, spare);
            if (slot == null) return false;
            spare.Buffering += OnBuffering;
            spare.Volume = 0;
            spare.Mute = true;
            if (!spare.Play(media)) return false;
            bool checkedSeek = false;
            var gate = new RecoveryGate(target, previousDuration);
            while (clock.Elapsed.TotalSeconds < 6)
            {
                await Task.Delay(65, work.Token);
                if (!StillStalled(work, original, target)) return false;
                var state = spare.State;
                if (state is VLCState.Error or VLCState.Ended or VLCState.Stopped) return false;
                if (state != VLCState.Playing || !spare.IsSeekable || spare.Length <= 0) continue;
                long length = spare.Length, time = spare.Time;
                if (!SourcePerformance.Compatible(target, length, previousDuration))
                { result = "时长不匹配"; return false; }
                var stats = media.Statistics;
                if (stats.DecodedVideo == 0) continue;
                if (!checkedSeek)
                {
                    checkedSeek = true;
                    spare.Mute = true;
                    // HLS often reports the preceding keyframe while applying :start-time.
                    // Let the decoder advance naturally when it is already near that point.
                    if (time < start - 2600 || time > target + 500)
                    {
                        spare.Time = start;
                        continue;
                    }
                }
                if (sample == null && time >= start - 200)
                {
                    var bitrate = media.Tracks.FirstOrDefault(t => t.TrackType == TrackType.Video).Bitrate;
                    double seconds = Math.Max(.001,clock.Elapsed.TotalSeconds);
                    sample = new SourcePerformance(seconds, Math.Max(stats.ReadBytes,stats.DemuxReadBytes) * 8.0 / seconds, bitrate);
                }
                if (!gate.Observe(time, length, stats.DisplayedPictures, true, Volatile.Read(ref cache))) continue;
                if (sample?.Shortfall(speed) == true) { result = "带宽不足"; return false; }
                if (backup.Source.Rule is { } rule && !SourceDiscovery.Enabled(library).Any(c => c.Host == rule.Host && c.Name == rule.Name))
                    return false;
                if (!StillStalled(work, original, target) || onlineSlot == null || player == null ||
                    activeMedia == null || engine == null || !slot.Fit(true)) return false;

                // Promote the already-decoding surface in the same dispatcher turn. No second URL open.
                spare.Buffering -= OnBuffering;
                var last = onlineSlot;
                var previousPlayer = player;
                var previous = activeMedia;
                var lastEngine = engine;
                Video.MediaPlayer = null;
                ReleaseSubtitles();
                player = spare;
                activeMedia = media;
                engine = owner;
                onlineSlot = slot;
                accepted = true;
                recoveryWork = null;
                RetireSlot(last, lastEngine, previousPlayer, previous);
                run?.Cancel();
                run = null;
                blockedRoutes.Add(original.Source);
                chosen = backup;
                episode = sources.Commit(episode, backup);
                sources.AddTrial(backup.Source, sample, "已接管");
                ResetTrackSelection(episode, subtitles);
                player.SetRate(speed);
                player.Volume = library.Volume;
                player.Mute = false;
                duration = length;
                position = Math.Max(target, time);
                resumeAt = position;
                resumeDuration = duration;
                recoveryAfter = Now + 12000;
                lastAdvance = Now;
                stalls = new();
                Buffering(0);
                ResetWait();
                HideMenu();
                UpdateClock();
                UpdateCrop();
                ApplyTrackPreferences();
                UpdateDanmaku();
                RefreshEpisodeControls();
                SaveProgress();
                Notify("已从当前进度切换至 " + backup.Source.Description);
                return true;
            }
            return false;
        }
        catch (Exception e) when (!accepted && (SourceDiscovery.Recoverable(e) ||
            e is InvalidOperationException or NotSupportedException or VLCException or UriFormatException))
        { return false; }
        finally
        {
            if (!accepted)
            {
                if (StillStalled(work, original, target))
                    sources.AddTrial(backup.Source, sample, result);
                if (spare != null) spare.Buffering -= OnBuffering;
                if (slot != null && owner != null && spare != null && media != null)
                    RetireSlot(slot, owner, spare, media);
                else
                {
                    spare?.Dispose();
                    media?.Dispose();
                    owner?.Dispose();
                }
            }
        }
    }
}
