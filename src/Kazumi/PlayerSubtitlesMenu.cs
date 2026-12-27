using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using static Kazumi.Core.SubtitlePreferences;

namespace Kazumi;

public partial class PlayerWindow
{
    private void FillTrackMenu()
    {
        if (player == null) return;
        Heading("字幕");
        Option("关闭字幕", player.Spu < 0, () => SelectCaptionTrack(-1));
        foreach (var track in player.SpuDescription.Where(t => t.Id >= 0))
            Option(TrackName(track.Name, "字幕"), player.Spu == track.Id, () => SelectCaptionTrack(track.Id));
        Option("载入本地字幕…", false, PickCaptions);
        Option("从 HTTPS 载入…", false, RemoteCaptions);
        if (subtitleWork != null) Option("取消字幕载入", false, CancelCaptionLoad);
        Option($"校准与显示   {DelayLabel()}", false, CaptionStyleMenu);
        Option("字幕管理与导入编码", false, ManageCaptions);
        Heading("音轨");
        var audio = player.AudioTrackDescription.Where(t => t.Id >= 0).ToArray();
        if (audio.Length == 0) Heading("当前视频没有音轨");
        foreach (var track in audio)
            Option(TrackName(track.Name, "音轨"), player.AudioTrack == track.Id, () =>
            {
                appliedAudio = true;
                if (player?.SetAudioTrack(track.Id) != true) Notify("当前音轨不可用");
            });
        Heading("换集偏好");
        Option("音轨    " + Label(Audio, library.AudioLanguage), false, () => MediaMenu("音轨偏好", () =>
        {
            foreach (var (key, name) in Audio)
                Option(name, library.AudioLanguage == key, () => { library.AudioLanguage = key; SaveLanguage(); });
        }));
        Option("内嵌字幕    " + Label(Captions, library.SubtitleLanguage), false, () => MediaMenu("内嵌字幕偏好", () =>
        {
            foreach (var (key, name) in Captions)
                Option(name, library.SubtitleLanguage == key, () => { library.SubtitleLanguage = key; SaveLanguage(); });
        }));
        void SaveLanguage() { save(); Notify("下次打开视频或换集时应用"); }
    }

    private void SelectCaptionTrack(int id)
    {
        CancelCaptionLoad();
        appliedCaptions = true;
        if (player?.SetSpu(id) != true) Notify("字幕轨切换失败");
        else ApplyCaptionDelay();
    }

    private void RemoteCaptions() => MediaMenu("HTTPS 字幕直链", () =>
    {
        var field = new TextBox
        {
            MaxLength = 8192, Margin = new(7, 2, 7, 5), Padding = new(9, 8, 9, 8),
            Background = Design.Ink("#37383B"), Foreground = Brushes.White, CaretBrush = Brushes.White,
            BorderBrush = Design.Ink("#30FFFFFF"), TextWrapping = TextWrapping.Wrap, MaxHeight = 82,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        };
        AutomationProperties.SetName(field, "HTTPS 字幕直链");
        Options.Children.Add(field);
        field.Loaded += (_, _) => field.Focus();
        Heading("最大 8 MiB，网址不会保存");
        Heading("编码    " + Label(Encodings, library.SubtitleEncoding));
        Option("载入字幕", false, Submit);
        field.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Enter) return;
            e.Handled = true;
            HideMenu();
            Submit();
        };
        void Submit() => LoadCaptions(field.Text.Trim(), true);
    });

    private void ManageCaptions() => MediaMenu("本集字幕", () =>
    {
        Option("导入编码    " + Label(Encodings, library.SubtitleEncoding), false, () => MediaMenu("选择字幕编码", () =>
        {
            foreach (var (key, name) in Encodings)
                Option(name, library.SubtitleEncoding == key, () =>
                {
                    library.SubtitleEncoding = key;
                    save();
                    Notify("下次载入字幕时应用");
                });
        }));
        Option("记住并恢复手选字幕", library.RestoreSubtitles, () =>
        {
            library.RestoreSubtitles = !library.RestoreSubtitles;
            save();
            Notify(library.RestoreSubtitles ? "继续按集保存字幕副本" : "新字幕将仅在本次播放中使用");
        });
        if (episode.ManualSubtitle != null)
        {
            Option("载入本集已保存字幕", false, () =>
            {
                try
                {
                    if (SubtitleFiles.Resolve(episode.ManualSubtitle) is { } path)
                    {
                        LoadCaptions(path, false, sibling: true);
                        return;
                    }
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
                Notify("本集保存的字幕副本不可用");
            });
            Option("移除本集字幕副本…", false, () => MediaMenu("移除手选字幕副本？", () =>
            {
                Heading("保留原文件，有同名字幕时恢复载入");
                Option("确认移除", false, RemoveManualCaptions);
                Option("取消", false, ManageCaptions);
            }));
        }
        else Heading("本集没有手选字幕副本");
        if (!string.IsNullOrWhiteSpace(episode.Subtitle))
            Option("重新载入同名字幕", false, () => LoadCaptions(episode.Subtitle, false, sibling: true));
    });

    private string DelayLabel() => $"{episode.SubtitleDelayMs / 1000d:+0.0;-0.0;0.0} 秒";

    private void CaptionStyleMenu() => MediaMenu("本集偏移    " + DelayLabel(), () =>
    {
        foreach (int delta in new[] { -1000, -100, 100, 1000, 0 })
        {
            string label = delta == 0 ? "恢复同步" :
                (delta < 0 ? "提前 " : "延后 ") + $"{Math.Abs(delta / 1000d):0.#} 秒";
            Option(label, delta == 0 && episode.SubtitleDelayMs == 0, () =>
            {
                int ms = delta == 0 ? 0 : Math.Clamp(episode.SubtitleDelayMs, -60000, 60000) + delta;
                episode.SubtitleDelayMs = Math.Clamp(ms, -60000, 60000);
                ApplyCaptionDelay();
                if (entry.Show.Id != 0) save();
                CaptionStyleMenu();
            });
        }
        Heading("重新打开播放窗口后应用");
        Option($"字幕字号    {library.SubtitleSize}%", false, () => MediaMenu("字幕字号", () =>
        {
            foreach (int size in Sizes)
                Option(size + "%", library.SubtitleSize == size, () => { library.SubtitleSize = size; SaveStyle(); });
        }));
        Option("黑色半透明底色", library.SubtitleBackground, () =>
        {
            library.SubtitleBackground = !library.SubtitleBackground;
            SaveStyle();
        });
        void SaveStyle() { save(); Notify("重新打开播放窗口后生效"); }
    });
}
