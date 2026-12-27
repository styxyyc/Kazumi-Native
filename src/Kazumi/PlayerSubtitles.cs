using LibVLCSharp.Shared;
using Microsoft.Win32;

namespace Kazumi;

public partial class PlayerWindow
{
    private readonly HashSet<string> transientSubtitles = [];
    private CancellationTokenSource? subtitleWork;
    private bool appliedAudio, appliedCaptions, startedTracks;
    private long checkTracks, finishTracks;
    private string? pendingSibling;
    private SubtitleStore SubtitleFiles => new(DataRoot);

    private string[] SubtitleEngineOptions() => ["--no-video-title-show", "--no-sub-autodetect-file", "--no-osd",
        "--subsdec-encoding=UTF-8", $"--sub-text-scale={Math.Clamp(library.SubtitleSize, 75, 200)}",
        "--freetype-background-color=0", $"--freetype-background-opacity={(library.SubtitleBackground ? 165 : 0)}"];

    private void PrepareSubtitles(Media media, Episode target)
    {
        ResetTrackSelection(target, AttachSavedSubtitle(media, target));
    }

    private void ResetTrackSelection(Episode target, bool stored)
    {
        appliedAudio = startedTracks = false;
        appliedCaptions = stored;
        checkTracks = finishTracks = 0;
        pendingSibling = stored ? null : target.Subtitle;
    }

    private bool AttachSavedSubtitle(Media media, Episode target)
    {
        if (!library.RestoreSubtitles || target.ManualSubtitle == null) return false;
        try
        {
            if (SubtitleFiles.Resolve(target.ManualSubtitle) is { } stored &&
                media.AddSlave(MediaSlaveType.Subtitle, 4, new Uri(stored)))
            {
                return true;
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or VLCException)
        { /* If the saved copy disappeared, the original sibling file is still available. */ }
        return false;
    }

    // Called from the UI timer after the new media is playable. Tracks may arrive after the first frame.
    private void ApplyTrackPreferences()
    {
        if (player == null || activeMedia == null) return;
        if (!startedTracks)
        {
            startedTracks = true;
            finishTracks = Now + 7000;
            ApplyCaptionDelay();
            if (!string.IsNullOrWhiteSpace(pendingSibling)) LoadCaptions(pendingSibling, false, sibling: true);
            pendingSibling = null;
        }
        if (Now < checkTracks || Now > finishTracks || appliedAudio && appliedCaptions) return;
        checkTracks = Now + 600;
        if (library.AudioLanguage == "Auto") appliedAudio = true;
        if (library.SubtitleLanguage == "Auto") appliedCaptions = true;
        if (appliedAudio && appliedCaptions) return;
        var metadata = activeMedia.Tracks;
        SubtitleTrackInfo Describe(int id, string name, TrackType type)
        {
            var info = metadata.FirstOrDefault(t => t.Id == id && t.TrackType == type);
            return new(id, info.Language, $"{info.Description} {name}");
        }
        if (!appliedAudio)
        {
            var choices = player.AudioTrackDescription.Select(t => Describe(t.Id, t.Name, TrackType.Audio));
            if (SubtitlePreferences.Choose(choices, library.AudioLanguage, player.AudioTrack) is { } id)
                appliedAudio = player.AudioTrack == id || player.SetAudioTrack(id);
        }
        if (!appliedCaptions && subtitleWork == null)
        {
            var choices = player.SpuDescription.Select(t => Describe(t.Id, t.Name, TrackType.Text)).ToArray();
            if (choices.Any(t => t.Id >= 0) &&
                SubtitlePreferences.Choose(choices, library.SubtitleLanguage, player.Spu) is { } id)
            {
                appliedCaptions = player.Spu == id || player.SetSpu(id);
                ApplyCaptionDelay();
            }
        }
    }

    private void ReleaseSubtitles()
    {
        CancelCaptionLoad();
        pendingSibling = null;
        foreach (string key in transientSubtitles.ToArray()) ForgetCopy(key);
    }

    private void CancelCaptionLoad()
    {
        subtitleWork?.Cancel();
        subtitleWork = null;
    }

    private void ForgetCopy(string? key)
    {
        if (key == null || library.Entries.SelectMany(e => e.Items).Any(e => e.ManualSubtitle == key)) return;
        try
        {
            SubtitleFiles.Remove(key);
            transientSubtitles.Remove(key);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // VLC can still have the file open. ReleaseSubtitles retries after the native player stops.
            transientSubtitles.Add(key);
        }
    }

    private void ApplyCaptionDelay() =>
        player?.SetSpuDelay(1000L * Math.Clamp(episode.SubtitleDelayMs, -60000, 60000));

    private void PickCaptions()
    {
        var target = episode;
        var picker = new OpenFileDialog
        {
            Title = "载入本地字幕", Filter = "字幕文件|*.srt;*.ass;*.ssa;*.vtt", CheckFileExists = true
        };
        if (picker.ShowDialog(this) == true && episode == target && !stopped && !closing)
            LoadCaptions(picker.FileName, false);
    }

    private async void LoadCaptions(string value, bool online, bool sibling = false)
    {
        if (player == null || stopped || closing) return;
        CancelCaptionLoad();
        using var request = new CancellationTokenSource();
        subtitleWork = request;
        var current = episode;
        var transport = player;
        bool remember = !sibling && library.RestoreSubtitles && entry.Show.Id != 0;
        string? key = null;
        if (online) Notify("正在读取字幕…");
        try
        {
            var files = SubtitleFiles;
            key = online
                ? await files.AddRemoteAsync(value, library.SubtitleEncoding, request.Token)
                : await files.AddLocalAsync(value, library.SubtitleEncoding, request.Token);
            if (request.IsCancellationRequested || current != episode || transport != player || stopped || closing) return;
            if (files.Resolve(key) is not { } path || !player.AddSlave(MediaSlaveType.Subtitle, new Uri(path).AbsoluteUri, true))
                throw new InvalidDataException("播放器未能载入字幕。");
            appliedCaptions = true;
            ApplyCaptionDelay();
            if (remember)
            {
                string? previous = current.ManualSubtitle;
                current.ManualSubtitle = key;
                key = null;
                save();
                ForgetCopy(previous);
                Notify("已为本集保存字幕");
            }
            else
            {
                transientSubtitles.Add(key);
                key = null;
                if (!sibling) Notify("已临时载入字幕");
            }
        }
        catch (OperationCanceledException) when (request.IsCancellationRequested) { }
        catch (Exception e) when (e is InvalidDataException or IOException or UnauthorizedAccessException or
            TimeoutException or HttpRequestException or ArgumentException or NotSupportedException or VLCException)
        {
            if (request.IsCancellationRequested || current != episode || closing) return;
            Notify(e is InvalidDataException or TimeoutException ? e.Message : "无法载入字幕，请检查文件和编码。");
        }
        finally
        {
            if (subtitleWork == request) subtitleWork = null;
            if (key != null) ForgetCopy(key);
        }
    }

    private void RemoveManualCaptions()
    {
        CancelCaptionLoad();
        var key = episode.ManualSubtitle;
        episode.ManualSubtitle = null;
        save();
        player?.SetSpu(-1);
        ForgetCopy(key);
        if (!string.IsNullOrWhiteSpace(episode.Subtitle)) LoadCaptions(episode.Subtitle, false, sibling: true);
        Notify(key != null && transientSubtitles.Contains(key) ? "将在关闭视频后清理副本" : "已移除本集手选字幕");
    }
}
