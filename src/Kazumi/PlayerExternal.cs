using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;

namespace Kazumi;

public partial class PlayerWindow
{
    private string? mpvExecutable;
    private CancellationTokenSource? externalWork;
    private Border? externalLayer;
    private bool ExternalActive => externalWork != null;

    private bool CanHandoff => !closing && !ExternalActive && !AwayFromPlayer && !transportLocked && !SyncplayActive &&
        ready && !stopped && !dragging && player is { CanPause: true, IsSeekable: true } && duration > 0 &&
        chosen is { Media.Playlist: null } && ExternalPlayback.CanPassVideo(chosen.Source, chosen.Playable);

    private void AddExternalOption() => Option("交给 mpv 播放…", false, () =>
    {
        if (!CanHandoff)
        {
            MediaMenu("暂时无法交接", () =>
            {
                Options.Children.Add(ExternalNote(SyncplayActive ? "请先退出一起看。" :
                    "请先播放可定位的本地视频、已下载的单个视频文件或公开的 HTTPS 视频直链。规则线路、签名链接和播放列表留在内置播放器。"));
                Option("返回播放", false, () => { });
            });
            return;
        }
        if (mpvExecutable == null || !MpvProcess.IsExecutable(mpvExecutable)) PickMpv();
        else ConfirmExternal(mpvExecutable, chosen!, null);
    });

    private static TextBlock ExternalNote(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Foreground = Brushes.Gainsboro,
        FontSize = 13, Margin = new Thickness(10, 5, 10, 8)
    };

    private void PickMpv()
    {
        var media = chosen;
        if (media == null || !CanHandoff) return;
        var picker = new OpenFileDialog
        {
            Title = "选择可信的 mpv.exe", Filter = "mpv 播放器|mpv.exe",
            CheckFileExists = true, CheckPathExists = true, AddExtension = false, Multiselect = false,
            DereferenceLinks = false, RestoreDirectory = true
        };
        if (picker.ShowDialog(this) != true || !CanHandoff || !ReferenceEquals(chosen, media)) return;
        if (!MpvProcess.IsExecutable(picker.FileName)) { Notify("请选择本机的 mpv.exe"); return; }
        mpvExecutable = picker.FileName;
        ConfirmExternal(mpvExecutable, media, null);
    }

    private string? HandoffSubtitle()
    {
        if (episode.ManualSubtitle != null)
        {
            try
            {
                var path = SubtitleFiles.Resolve(episode.ManualSubtitle);
                if (ExternalPlayback.CanPassSubtitle(path) && MpvProcess.LocalFile(path)) return path;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException or ArgumentException) { }
        }
        return ExternalPlayback.CanPassSubtitle(episode.Subtitle) && MpvProcess.LocalFile(episode.Subtitle) ? episode.Subtitle : null;
    }

    private void ConfirmExternal(string executable, StreamChoice media, string? subtitle)
    {
        if (!ReferenceEquals(chosen, media) || !CanHandoff) return;
        MediaMenu("确认交给 mpv 播放？", () =>
        {
            Options.Children.Add(ExternalNote("将启动你选择的程序，并提供当前视频地址和进度。关闭 mpv 后会回传播放位置。"));
            Options.Children.Add(ExternalNote(executable));
            var name = media.Source.Online ? new Uri(media.Playable).IdnHost : Path.GetFileName(media.Playable);
            Options.Children.Add(ExternalNote($"{name}   ·   {Format(position)}"));
            if (HandoffSubtitle() is { } file)
            {
                var item = Option(subtitle == null ? "同时传递外部字幕" : "已选字幕 · " + Path.GetFileName(file),
                    subtitle != null, () => ConfirmExternal(executable, media, subtitle == null ? file : null));
                item.ToolTip = file;
            }
            Option("确认交接", true, () =>
            {
                if (!ReferenceEquals(chosen, media) || !CanHandoff) { Notify("播放内容已变化，请重新选择"); return; }
                StartExternal(new(executable, media.Source, media.Playable, subtitle, position, duration,
                    library.Volume, speed, episode.SubtitleDelayMs));
            });
            Option("重新选择 mpv.exe…", false, PickMpv);
            Option("取消", false, () => { });
        });
    }

    private async void StartExternal(MpvTarget target)
    {
        if (!CanHandoff || player == null) return;
        EndBoost();
        bool resumeOnError = player.IsPlaying && !pausedIntent;
        SaveProgress();
        player.SetPause(pausedIntent = true);
        using var request = new CancellationTokenSource();
        externalWork = request;
        StopSystemMedia();
        HideMenu();
        countdownCard.Visibility = Visibility.Collapsed;
        var note = TransportText("正在打开 mpv…", 16);
        note.TextAlignment = TextAlignment.Center;
        var panel = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        panel.Children.Add(note);
        var back = TransportButton("返回内置播放器", () =>
        {
            if (request == externalWork) FinishExternal(true, false, "已返回内置播放器");
        });
        back.Margin = new(0, 20, 0, 0);
        back.HorizontalAlignment = HorizontalAlignment.Center;
        back.Height = 37;
        panel.Children.Add(back);
        externalLayer = new Border { Background = new SolidColorBrush(Color.FromArgb(204, 8, 10, 13)), Child = panel };
        Panel.SetZIndex(externalLayer, 120);
        Overlay.Children.Add(externalLayer);
        var updates = new Progress<MpvPoint>(point =>
        {
            if (request != externalWork || closing) return;
            position = ExternalPlayback.Bound(point.Position, duration);
            note.Text = $"mpv 正在播放   ·   {Format(position)}" + (point.SubtitleFailed ? "\n外部字幕未载入" : "");
            if (Now - lastSave >= 5000) SaveProgress(periodic:true);
        });
        try
        {
            var result = await Task.Run(() => MpvSession.PlayAsync(target, updates, request.Token), request.Token);
            if (request != externalWork || closing) return;
            position = ExternalPlayback.Bound(result.Position, duration);
            FinishExternal(false, result.Completed, $"已同步到 {Format(position)}");
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException or
            System.ComponentModel.Win32Exception or System.Text.Json.JsonException or ArgumentException or
            OperationCanceledException or InvalidOperationException or NotSupportedException or TimeoutException)
        {
            if (request != externalWork || closing) return;
            FinishExternal(resumeOnError, false, "mpv 播放失败，已返回内置播放器");
        }
    }

    private void FinishExternal(bool play, bool completed, string note)
    {
        CloseExternal();
        if (closing || player == null || !ready || stopped) return;
        lastAdvance = Now;
        Reveal();
        if (completed)
        {
            position = duration;
            SaveProgress(ended: true);
            stopped = true;
            UpdateClock();
            ShowRestart("mpv 已播完本集", "重新播放");
            return;
        }
        Seek(position);
        player.SetPause(pausedIntent = !play);
        SaveProgress();
        Notify(note);
    }

    private void CloseExternal()
    {
        var request = externalWork;
        externalWork = null;
        request?.Cancel();
        if (externalLayer != null) Overlay.Children.Remove(externalLayer);
        externalLayer = null;
    }
}
