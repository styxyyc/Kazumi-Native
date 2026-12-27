using System.ComponentModel;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

internal static class DanmakuAccess
{
    internal const string Key = "DandanPlay";

    internal static DanmakuClient Open()
    {
        var parts = WindowsCredentialStore.Get(Key)?.Split('\n');
        if (parts is not [var id, var secret]) throw new InvalidDataException("请在设置的弹幕页重新启用弹弹play。");
        return new(id, secret);
    }

    internal static bool Recoverable(Exception ex) => ex is IOException or UnauthorizedAccessException or
        InvalidDataException or Win32Exception or HttpRequestException or OperationCanceledException or
        JsonException or ArgumentException or NotSupportedException;

    internal static string Reason(Exception ex) => ex switch
    {
        InvalidDataException => ex.Message,
        Win32Exception => "无法访问 Windows 凭据管理器。",
        HttpRequestException or OperationCanceledException => "连接失败或超时，请检查网络。",
        IOException or UnauthorizedAccessException => "无法读写本机数据，请检查文件权限。",
        _ => "弹幕资料格式异常，请检查来源。"
    };

    internal static StackPanel Stepper(string label, int current, int minimum, int maximum, int step,
        Func<int, string> format, Action<int> apply, bool player = false)
    {
        string color = player ? "#FFFFFF" : Pale;
        var value = Text(format(current), 13, color, true);
        value.TextAlignment = TextAlignment.Center;
        value.Width = 65;
        var minus = ButtonOf(Text("−", 18, color), "减小" + label, null);
        var plus = ButtonOf(Text("+", 17, color), "增大" + label, null);
        foreach (var button in new[] { minus, plus })
        {
            button.Width = button.Height = 29;
            button.Background = Ink(player ? "#1CFFFFFF" : Fill);
        }
        void Change(int delta)
        {
            current = Math.Clamp(current + delta, minimum, maximum);
            value.Text = format(current);
            minus.IsEnabled = current > minimum;
            plus.IsEnabled = current < maximum;
            if (delta != 0) apply(current);
        }
        minus.Click += (_, _) => Change(-step);
        plus.Click += (_, _) => Change(step);
        Change(0);
        return Row(minus, value, plus);
    }
}

public partial class MainWindow
{
    private sealed partial class PreferencesWindow
    {
        private void DanmakuSettings()
        {
            var style = Settings.Danmaku;
            UIElement Step(string name, int value, int min, int max, int step, string unit, Action<int> change) =>
                Setting(name, DanmakuAccess.Stepper(name, value, min, max, step, n => n + unit,
                    n => { change(n); main.Save(); }));

            Group("弹幕显示",
                Switch("显示弹幕", style.Visible, b => style.Visible = b),
                Switch("隐藏固定弹幕", style.HideFixed, b => style.HideFixed = b),
                Step("字号", style.FontSize, 12, 34, 1, "", n => style.FontSize = n),
                Step("最多行数", style.Rows, 1, 18, 1, " 行", n => style.Rows = n),
                Step("横穿时间", style.TravelSeconds, 4, 14, 1, " 秒", n => style.TravelSeconds = n),
                Step("不透明度", style.OpacityPercent, 15, 100, 5, "%", n => style.OpacityPercent = n));

            var words = new TextBox
            {
                Text = style.BlockedWords, MaxLength = 4096, TextWrapping = TextWrapping.Wrap,
                AcceptsReturn = true, MinLines = 2, MaxLines = 5, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
            }.Gap(11, 9, 11, 9);
            AutomationProperties.SetName(words, "弹幕屏蔽词");
            words.LostKeyboardFocus += (_, _) =>
            {
                if (style.BlockedWords == words.Text) return;
                style.BlockedWords = words.Text;
                main.Save();
            };
            Group("屏蔽词", words);
            Note("用逗号或换行分隔，最多匹配 80 个关键词。");

            var stored = Settings.Entries.SelectMany(e => e.Items).Where(e => e.DanmakuCache != null).ToList();
            var clear = Link("清除本机弹幕", $"{stored.Count} 集", () =>
            {
                if (MessageBox.Show(this, "要清除所有已保留的弹幕副本和时间偏移吗？原文件不受影响。",
                    "清除本机弹幕", MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
                var files = new DanmakuFiles(main.dataRoot);
                int failures = 0;
                foreach (var ep in stored)
                {
                    if (ep.DanmakuCache is not { } key) continue;
                    try { files.Remove(key); }
                    catch (Exception ex) when (DanmakuAccess.Recoverable(ex)) { failures++; continue; }
                    ep.DanmakuCache = null;
                    ep.DanmakuOffset = 0;
                }
                main.Save();
                Render();
                if (failures > 0) MessageBox.Show(this, $"{failures} 集未能清除，请检查文件权限。", "清除本机弹幕");
            });
            clear.IsEnabled = stored.Count != 0;
            Group("本机副本", Switch("按集保留新导入的弹幕", style.Remember, b => style.Remember = b), clear);
            Note("播放时可导入 Bilibili XML、弹弹 JSON 或 HTTPS 网址。测试片仅本次使用。");
            DanmakuService(style);
        }

        private void DanmakuService(DanmakuPreferences style)
        {
            if (style.OnlineEnabled)
            {
                Group("弹弹play", Link("关闭并删除凭据", "已启用", () =>
                {
                    if (MessageBox.Show(this, "要删除此设备上的弹弹play 凭据吗？已保留的弹幕仍可使用。",
                        "关闭在线弹幕", MessageBoxButton.OKCancel, MessageBoxImage.Question) != MessageBoxResult.OK) return;
                    try
                    {
                        WindowsCredentialStore.Delete(DanmakuAccess.Key);
                        style.OnlineEnabled = false;
                        main.Save();
                        Render();
                    }
                    catch (Exception ex) when (DanmakuAccess.Recoverable(ex))
                    { MessageBox.Show(this, DanmakuAccess.Reason(ex), "关闭在线弹幕"); }
                }));
                Note("在播放器的弹幕菜单中搜索作品并选择剧集。只会提交你确认的片名和选择的编号。");
                return;
            }
            var id = new TextBox { MaxLength = 256, Width = 199, Height = 32, Padding = new(9, 4, 9, 4) };
            var secret = new PasswordBox
            {
                MaxLength = 256, Width = 199, Height = 32, Padding = new(9, 5, 9, 5), BorderThickness = new(1),
                Background = Ink(Fill), Foreground = Ink(Pale), BorderBrush = Ink(Hairline), CaretBrush = Ink(Pale)
            };
            AutomationProperties.SetName(id, "弹弹play AppId");
            AutomationProperties.SetName(secret, "弹弹play AppSecret");
            var verify = Pill("验证并启用", null, null, true);
            verify.Height = 34;
            var message = Text("", 12, Muted);
            var bar = new DockPanel().Gap(13, 9, 13, 9);
            DockPanel.SetDock(verify, Dock.Right);
            bar.Children.Add(verify);
            bar.Children.Add(message.Gap(r: 5));
            Group("弹弹play", Setting("AppId", id), Setting("AppSecret", secret), bar);
            Note("仅使用你在弹弹play 开发者中心获批的应用凭据。验证会请求季度列表，成功后凭据仅存放在 Windows 凭据管理器。");
            CancellationTokenSource? running = null;
            bar.Unloaded += (_, _) => { running?.Cancel(); secret.Clear(); };
            verify.Click += async (_, _) =>
            {
                if (running != null) { running.Cancel(); return; }
                using var work = new CancellationTokenSource();
                running = work;
                id.IsEnabled = secret.IsEnabled = false;
                verify.Content = Text("取消", 13, Opposite, true);
                message.Text = "正在验证…";
                try
                {
                    var client = new DanmakuClient(id.Text, secret.Password);
                    await client.VerifyAsync(work.Token);
                    work.Token.ThrowIfCancellationRequested();
                    WindowsCredentialStore.Set(DanmakuAccess.Key, id.Text.Trim() + "\n" + secret.Password.Trim());
                    secret.Clear();
                    style.OnlineEnabled = true;
                    main.Save();
                    Render();
                }
                catch (Exception ex) when (DanmakuAccess.Recoverable(ex))
                {
                    message.Text = work.IsCancellationRequested ? "已取消" : DanmakuAccess.Reason(ex);
                    message.ToolTip = message.Text;
                }
                finally
                {
                    running = null;
                    id.IsEnabled = secret.IsEnabled = true;
                    verify.Content = Text("验证并启用", 13, Opposite, true);
                }
            };
        }
    }
}
