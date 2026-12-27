using System.IO;
using System.Windows;
using System.Windows.Controls;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

internal static class PlayerSmoke
{
    internal static void TemporaryCredential()
    {
        string key = "Smoke-" + Guid.NewGuid().ToString("N");
        if (WindowsCredentialStore.Get(key) != null) throw new Exception("Unexpected credential collision");
        try
        {
            WindowsCredentialStore.Set(key, "合成凭据\nno-user-data");
            if (WindowsCredentialStore.Get(key) != "合成凭据\nno-user-data") throw new Exception("Credential encoding");
        }
        finally { WindowsCredentialStore.Delete(key); }
        if (WindowsCredentialStore.Get(key) != null) throw new Exception("Credential cleanup");
        Console.WriteLine("Credential Manager temporary local fixture passed.");
    }

    internal static async Task Run(Window owner, string root, string sample)
    {
        string copy = Path.Combine(root, "alternate.mp4");
        File.Copy(sample, copy, true);
        var library = new Library { Online = false, Resume = false, MaxStreamHeight = 720, DefaultSpeed = 1.25f };
        var work = new Entry(new Show(-100, "画面与字幕测试")) { IntroSeconds = 3 };
        work.Bind([new(1, "第 1 集", copy)], "副本");
        work.Bind([new(1, "第 1 集", sample)], "主片");
        var window = new PlayerWindow(work, work.Current!, library, () => {})
            { DataRoot = root, Owner = owner, ShowInTaskbar = false };
        void Click(Button b)
        {
            if (!b.IsEnabled) throw new Exception("Disabled player control " + b.Name);
            b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            window.UpdateLayout();
        }
        void Choose(string label)
        {
            var choices = window.Options.Children.OfType<Button>();
            var target = choices.FirstOrDefault(b => (b.ToolTip as string)?.StartsWith(label) == true);
            Click(target ?? throw new Exception("Missing player action " + label + " / " +
                string.Join(" ", choices.Select(c => c.ToolTip))));
        }
        static async Task Until(Func<bool> f, string name)
        {
            for (int i = 0; i < 80; ++i) { if (f()) return; await Task.Delay(100); }
            throw new Exception("Timeout " + name);
        }
        try
        {
            window.Show();
            await Until(() => window.PlayButton.IsEnabled && window.Video.MediaPlayer?.Time > 3100, "skip opening");
            Click(window.PlayButton);
            await Until(() => window.Video.MediaPlayer?.State == VLCState.Paused, "pause");
            await Task.Delay(400);
            var before = window.Video.MediaPlayer!.Time;
            Click(window.SourceButton);
            Choose("alternate.mp4");
            await Until(() => work.Current!.Source == copy && window.Video.MediaPlayer?.State == VLCState.Paused, "reopen paused");
            await Task.Delay(900);
            var after = window.Video.MediaPlayer!.Time;
            if (Math.Abs(before - after) > 950) throw new Exception($"Position changed {before} -> {after}");
            Click(window.MoreButton);
            Choose("画面与画质");
            Choose("铺满窗口");
            if (!library.FillVideo || string.IsNullOrEmpty(window.Video.MediaPlayer.CropGeometry)) throw new Exception("Crop");
            Click(window.MoreButton);
            Choose("画面与画质");
            Choose("适应窗口");
            if (library.FillVideo) throw new Exception("Fit");
            Click(window.MoreButton);
            Choose("弹幕");
            if (window.Options.Children.Count < 3) throw new Exception("Danmaku menu");
            Click(window.TracksButton);
            if (window.Options.Children.Count < 3) throw new Exception("Tracks menu");
            Click(window.TracksButton);
            Click(window.MiniButton);
            if (!window.Topmost) throw new Exception("PiP");
            Click(window.MiniButton);
            Click(window.PlayButton);
            await Until(() => window.Video.MediaPlayer?.Time > after + 500, "resume");
            Console.WriteLine($"Player switches {before} -> {after} ms paused, crop, PiP, captions, danmaku and resume passed.");
        }
        finally { window.Close(); }
    }
}
