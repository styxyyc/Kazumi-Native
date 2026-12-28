using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;
using static Kazumi.Core.SubtitlePreferences;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesView
    {
        private void SubtitleSettings()
        {
            Group("音轨与内嵌字幕",
                Picker("优先音轨", Audio, Settings.AudioLanguage, key => Settings.AudioLanguage = key),
                Picker("内嵌字幕", Captions, Settings.SubtitleLanguage, key => Settings.SubtitleLanguage = key));
            Note("打开视频或换集时应用。找不到匹配语言或原声标记时沿用视频默认轨道。手选和同名字幕优先。");
            Group("外挂字幕",
                Switch("导入同名字幕", Settings.ImportSubtitles, v => Settings.ImportSubtitles = v),
                Switch("记住并恢复手选字幕", Settings.RestoreSubtitles, v => Settings.RestoreSubtitles = v),
                Picker("导入编码", Encodings, Settings.SubtitleEncoding, key => Settings.SubtitleEncoding = key));
            Note("手选字幕只保存本集的文本副本，不保存网址。自动识别优先读取 Unicode，其次尝试 GB18030。若有乱码，请选择编码后重新载入。");
            Group("字幕显示",
                Picker("字号", Sizes.Select(n => (n.ToString(), n + "%")).ToArray(),
                    Settings.SubtitleSize.ToString(), key => Settings.SubtitleSize = int.Parse(key)),
                Switch("黑色半透明底色", Settings.SubtitleBackground, v => Settings.SubtitleBackground = v));
            Note("字号和底色在重新打开播放窗口后生效。图片字幕或自带样式的字幕可能保持原样。字幕偏移可在播放器内按集校准。");

            StackPanel Picker(string title, (string Key, string Name)[] choices, string current, Action<string> changed)
            {
                var row = new StackPanel();
                var options = new WrapPanel { Visibility = Visibility.Collapsed }.Gap(8, 0, 8, 8);
                var arrow = IconOf("down", 15, Quiet).Gap(7);
                var summary = Text(SubtitlePreferences.Label(choices, current), 14, Muted);
                var value = Row(summary, arrow);
                var button = ButtonOf(Setting(title, value), title, () =>
                {
                    bool expand = options.Visibility == Visibility.Collapsed;
                    options.Visibility = expand ? Visibility.Visible : Visibility.Collapsed;
                    arrow.RenderTransformOrigin = new(.5, .5);
                    arrow.RenderTransform = new System.Windows.Media.RotateTransform(expand ? 180 : 0);
                });
                button.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                row.Children.Add(button);
                var picks = new Dictionary<string, Button>();
                foreach (var (key, label) in choices)
                {
                    var pick = ButtonOf(Text(label, 13), label, () =>
                    {
                        current = key;
                        summary.Text = label;
                        changed(key);
                        main.Save();
                        UpdateChoices();
                        if (options.IsKeyboardFocusWithin) button.Focus();
                        options.Visibility = Visibility.Collapsed;
                        arrow.RenderTransform = null;
                    });
                    pick.Padding = new(11, 6, 11, 6);
                    picks.Add(key, pick);
                    options.Children.Add(pick.Gap(4, 2, 2, 4));
                }
                void UpdateChoices()
                {
                    foreach (var (key, pick) in picks)
                    {
                        bool selected = key == current;
                        pick.Background = Ink(selected ? Amber : Fill);
                        ((TextBlock)pick.Content).Foreground = Ink(selected ? OnAccent : Pale);
                        AutomationProperties.SetItemStatus(pick, selected ? "已选择" : "");
                    }
                }
                UpdateChoices();
                row.Children.Add(options);
                return row;
            }
        }
    }
}
