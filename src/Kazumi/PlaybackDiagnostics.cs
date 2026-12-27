using System.Diagnostics;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using LibVLCSharp.Shared;
using static Kazumi.Design;

namespace Kazumi;

internal static class PlaybackDiagnostics
{
    internal static async Task CheckSample(string path, Action<double> decoded, CancellationToken ct)
    {
        using var engine = new LibVLC("--quiet", "--vout=dummy", "--no-audio", "--no-spu", "--no-sub-autodetect-file", "--avcodec-hw=none");
        using var media = new Media(engine, new Uri(path));
        using var probe = new MediaPlayer(engine);
        var timer = Stopwatch.StartNew();
        if (!probe.Play(media)) throw new InvalidDataException("无法打开本机样片");
        int before = 0;
        while (timer.Elapsed < TimeSpan.FromSeconds(12))
        {
            await Task.Delay(50, ct).ConfigureAwait(false);
            if (probe.State is VLCState.Error or VLCState.Ended or VLCState.Stopped)
                throw new InvalidDataException("解码器提前停止");
            int frames = media.Statistics.DecodedVideo;
            if (before == 0 && frames > 0 && probe.IsSeekable)
            {
                if (!media.Tracks.Any(t => t.TrackType == TrackType.Video &&
                    Encoding.ASCII.GetString(BitConverter.GetBytes(t.Codec)).ToLowerInvariant() is "h264" or "avc1"))
                    throw new InvalidDataException("样片的 H.264 视频轨缺失");
                decoded(timer.Elapsed.TotalSeconds);
                before = frames;
                probe.Time = 10_000;
            }
            else if (before > 0 && frames > before && probe.Time is >= 10_200 and <= 14_000 && probe.IsPlaying)
                return;
        }
        throw new TimeoutException("样片播放或跳转超时");
    }
}

public partial class MainWindow
{
    private async void RunPlaybackCheck()
    {
        var ct = ShowSheet("播放诊断");
        Dialog.Children.Add(Para("使用本机的模拟网页和静音样片《暮色湖畔》。不会访问视频站点，也不会写入观看历史。", 13).Gap(b: 16));
        TextBlock Step(string label)
        {
            var line = new DockPanel();
            var result = Text("等待", 13, Muted);
            DockPanel.SetDock(result, Dock.Right);
            line.Children.Add(result);
            line.Children.Add(Text(label, 14, Pale, true));
            Dialog.Children.Add(new Border { Child = line, Background = Ink(Surface), Padding = new(13, 13, 13, 13), CornerRadius = new(10) }.Gap(b: 7));
            return result;
        }
        void Report(TextBlock row, string message, bool success = false)
        {
            if (ct.IsCancellationRequested) return;
            row.Text = message;
            row.Foreground = Ink(success ? Amber : Muted);
        }

        var web = Step("网页视频地址识别");
        var local = Step("本地 H.264 解码");
        var seek = Step("跳转到 10 秒并继续播放");
        var notes = Para("", 13).Gap(t: 7, b: 12);
        Dialog.Children.Add(notes);
        var actions = Row();
        var quit = Pill("取消检测", null, Dismiss);
        actions.Children.Add(quit);
        Dialog.Children.Add(actions);
        var messages = new List<string>();
        Report(web, "检测中…");
        try
        {
            var url = await WebMediaResolver.SelfTestAsync(dataRoot, ct);
            if (!RuleClient.PublicHttps(url, out _)) throw new InvalidDataException("无法提取视频地址。");
            Report(web, "通过", true);
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            if (ct.IsCancellationRequested) return;
            Report(web, "未通过");
            messages.Add("请检查 Microsoft Edge WebView2 运行时是否可用。");
        }
        if (ct.IsCancellationRequested) return;
        Report(local, "检测中…");
        try
        {
            var onFrame = new Progress<double>(seconds =>
            {
                if (seek.Text == "通过") return;
                Report(local, $"通过 · {seconds:0.00} 秒", true);
                Report(seek, "检测中…");
            });
            await Task.Run(() => PlaybackDiagnostics.CheckSample(Asset("Dusk.mp4"),
                seconds => ((IProgress<double>)onFrame).Report(seconds), ct), ct);
            Report(seek, "通过", true);
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        {
            if (ct.IsCancellationRequested) return;
            if (local.Text == "检测中…") { Report(local, "未通过"); Report(seek, "已跳过"); }
            else Report(seek, "未通过");
            messages.Add("请检查程序目录中的 Assets 和 libvlc 文件夹是否完整。");
        }
        if (ct.IsCancellationRequested) return;
        notes.Text = messages.Count == 0 ? "三项检测通过。可播放样片检查实际画面和操作。" : string.Join(" ", messages);
        actions.Children.Clear();
        actions.Children.Add(Pill("播放样片", "play", () => Play(demo), true));
        actions.Children.Add(Pill("重新检测", "repeat", RunPlaybackCheck).Gap(9));
        actions.Children.Add(Pill("完成", null, Dismiss).Gap(9));
    }
}
