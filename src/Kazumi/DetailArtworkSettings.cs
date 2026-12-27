using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void OpenTmdbSettings()
    {
        var ct = ShowSheet("TMDB 剧照");
        Dialog.Children.Add(Para("开启后，查看详情时会向 TMDB 发送公开番名和首播年份，自动匹配分集剧照。个人文件名和观看进度不会发送。本地视频优先使用 Windows 提供的缩略图。").Gap(b: 12));
        if (!library.Online) Dialog.Children.Add(Para("已关闭在线资料，暂时无法验证或加载剧照。", 13, Amber).Gap(b: 10));

        if (library.TmdbEnabled)
        {
            Dialog.Children.Add(Row(IconOf("check", 16, Amber), Text("已启用剧照", 14, Pale, true).Gap(l: 8)).Gap(b: 10));
            Dialog.Children.Add(Pill("关闭并删除令牌", "trash", () => Confirm("关闭分集剧照",
                "确定删除这台电脑保存的 TMDB 读取令牌？手动匹配的剧集和集号会保留。", () =>
                {
                    try
                    {
                        WindowsCredentialStore.Delete(TmdbKey);
                        library.TmdbEnabled = false;
                        ResetDetailArtwork();
                        Save();
                        Refresh();
                        Notify("已删除 TMDB 读取令牌");
                    }
                    catch (Exception error) when (TmdbFailure(error)) { Notify(TmdbMessage(error)); }
                })).Gap(b: 18));
        }

        const string label = "API Read Access Token";
        Dialog.Children.Add(Text(library.TmdbEnabled ? "更换 " + label : label, 13, Muted).Gap(b: 7));
        var token = new PasswordBox
        {
            MaxLength = 1280, Height = 38, Padding = new(10, 6, 10, 6), BorderThickness = new(1),
            Background = Ink(Fill), Foreground = Ink(Pale), BorderBrush = Ink(Hairline), CaretBrush = Ink(Pale)
        };
        AutomationProperties.SetName(token, label);
        token.Unloaded += (_, _) => token.Clear();
        Dialog.Children.Add(token);
        Dialog.Children.Add(Para("仅保存在本机 Windows 凭据管理器中。", 12).Gap(t: 6));
        var status = Para("", 13, Amber);
        var verify = Pill(library.TmdbEnabled ? "验证并更换" : "验证并启用", null, null, true);
        verify.IsEnabled = library.Online;
        verify.Click += async (_, _) =>
        {
            if (!library.Online) { status.Text = "请先打开在线资料。"; return; }
            string value = token.Password.Trim();
            if (value.Length == 0) { status.Text = "请输入 TMDB 读取令牌。"; return; }
            using var work = CancellationTokenSource.CreateLinkedTokenSource(ct, network.Token);
            verify.IsEnabled = token.IsEnabled = false;
            status.Text = "正在验证…";
            try
            {
                await new TmdbArtwork(value).VerifyAsync(work.Token);
                work.Token.ThrowIfCancellationRequested();
                if (!library.Online) return;
                WindowsCredentialStore.Set(TmdbKey, value);
                library.TmdbEnabled = true;
                ResetDetailArtwork();
                Save();
                Dismiss();
                Refresh();
                Notify("已启用 TMDB 分集剧照");
            }
            catch (Exception error) when (TmdbFailure(error))
            { if (!ct.IsCancellationRequested) status.Text = TmdbMessage(error); }
            finally { token.IsEnabled = true; verify.IsEnabled = library.Online; }
        };
        Dialog.Children.Add(status.Gap(t: 4));
        Dialog.Children.Add(Row(verify, DetailLink("link", "获取读取令牌", () =>
            OpenDetailPage("https://www.themoviedb.org/settings/api")).Gap(l: 18)).Gap(t: 10));
        Dialog.Children.Add(TmdbCredit());
    }

    private static FrameworkElement TmdbCredit()
    {
        // Original TMDB attribution mark from the macOS app's TMDB.imageset.
        const string path = "M 191.85 35.37 h 63.9 A 17.67 17.67 0 0 0 273.42 17.7 h 0 A 17.67 17.67 0 0 0 255.75 0 h -63.9 A 17.67 17.67 0 0 0 174.18 17.7 h 0 A 17.67 17.67 0 0 0 191.85 35.37 Z M 10.1 35.42 h 7.8 V 6.92 H 28 V 0 H 0 v 6.9 H 10.1 Z m 28.1 0 H 46 V 8.25 h .1 L 55.05 35.4 h 6 L 70.3 8.25 h .1 V 35.4 h 7.8 V 0 H 66.45 l -8.2 23.1 h -.1 L 50 0 H 38.2 Z M 89.14 .12 h 11.7 a 33.56 33.56 0 0 1 8.08 1 18.52 18.52 0 0 1 6.67 3.08 15.09 15.09 0 0 1 4.53 5.52 18.5 18.5 0 0 1 1.67 8.25 16.91 16.91 0 0 1 -1.62 7.58 16.3 16.3 0 0 1 -4.38 5.5 19.24 19.24 0 0 1 -6.35 3.37 24.53 24.53 0 0 1 -7.55 1.15 H 89.14 Z m 7.8 28.2 h 4 a 21.66 21.66 0 0 0 5 -.55 A 10.58 10.58 0 0 0 110 26 a 8.73 8.73 0 0 0 2.68 -3.35 11.9 11.9 0 0 0 1 -5.08 9.87 9.87 0 0 0 -1 -4.52 9.17 9.17 0 0 0 -2.63 -3.18 A 11.61 11.61 0 0 0 106.22 8 a 17.06 17.06 0 0 0 -4.68 -.63 h -4.6 Z M 133.09 .12 h 13.2 a 32.87 32.87 0 0 1 4.63 .33 12.66 12.66 0 0 1 4.17 1.3 7.94 7.94 0 0 1 3 2.72 8.34 8.34 0 0 1 1.15 4.65 7.48 7.48 0 0 1 -1.67 5 9.13 9.13 0 0 1 -4.43 2.82 V 17 a 10.28 10.28 0 0 1 3.18 1 8.51 8.51 0 0 1 2.45 1.85 7.79 7.79 0 0 1 1.57 2.62 9.16 9.16 0 0 1 .55 3.2 8.52 8.52 0 0 1 -1.2 4.68 9.32 9.32 0 0 1 -3.1 3 A 13.38 13.38 0 0 1 152.32 35 a 22.5 22.5 0 0 1 -4.73 .5 h -14.5 Z m 7.8 14.15 h 5.65 a 7.65 7.65 0 0 0 1.78 -.2 4.78 4.78 0 0 0 1.57 -.65 3.43 3.43 0 0 0 1.13 -1.2 3.63 3.63 0 0 0 .42 -1.8 A 3.3 3.3 0 0 0 151 8.6 a 3.42 3.42 0 0 0 -1.23 -1.13 A 6.07 6.07 0 0 0 148 6.9 a 9.9 9.9 0 0 0 -1.85 -.18 h -5.3 Z m 0 14.65 h 7 a 8.27 8.27 0 0 0 1.83 -.2 4.67 4.67 0 0 0 1.67 -.7 3.93 3.93 0 0 0 1.23 -1.3 3.8 3.8 0 0 0 .47 -1.95 3.16 3.16 0 0 0 -.62 -2 4 4 0 0 0 -1.58 -1.18 8.23 8.23 0 0 0 -2 -.55 15.12 15.12 0 0 0 -2.05 -.15 h -5.9 Z";
        var logo = new System.Windows.Shapes.Path
        {
            Width = 123, Height = 16, Stretch = Stretch.Uniform, Data = Geometry.Parse(path),
            Fill = Fade(true, (0, "#90CEA1"), (.56, "#3CBEC9"), (1, "#00B3E5"))
        };
        var button = ButtonOf(logo, "The Movie Database", () => OpenDetailPage("https://www.themoviedb.org/"));
        button.HorizontalAlignment = HorizontalAlignment.Left;
        var panel = new StackPanel().Gap(t: 21);
        panel.Children.Add(button);
        panel.Children.Add(Para("This product uses the TMDB API but is not endorsed or certified by TMDB.", 12).Gap(t: 9));
        return panel;
    }
}
