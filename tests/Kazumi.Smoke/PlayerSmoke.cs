using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media.Imaging;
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

    private static void Capture(FrameworkElement element, string name)
    {
        element.UpdateLayout();
        if (!element.IsVisible || PresentationSource.FromVisual(element) == null)
            throw new Exception("No visible player overlay");
        var target = new RenderTargetBitmap((int)element.ActualWidth, (int)element.ActualHeight, 96, 96,
            System.Windows.Media.PixelFormats.Pbgra32);
        target.Render(element);
        var png = new PngBitmapEncoder();
        png.Frames.Add(BitmapFrame.Create(target));
        using var file = File.Create(Path.Combine(".builds", "screens", name + ".png"));
        png.Save(file);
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
            if (Math.Abs(before - after) > 320) throw new Exception($"Position changed {before} -> {after}");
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
            Click(window.MoreButton);
            Choose("画面与画质");
            var hint = string.Join(" | ", window.Options.Children.OfType<Button>().Select(c => c.ToolTip));
            if (hint.Contains("360p")) throw new Exception("Adaptive stream menu on local MP4");
            Console.WriteLine("Enhancement eligibility: " + hint);
            var at = window.Video.MediaPlayer.Time;
            Click(window.PlayButton);
            await Until(() => window.Video.MediaPlayer?.State == VLCState.Paused, "enhancement pause");
            Choose("2× 画面增强");
            await Until(() => window.Enhanced?.Presented > 0 && window.PlayButton.IsEnabled, "2x first output " + hint);
            await Task.Delay(600);
            if (window.Enhanced?.View.IsVisible != true) throw new Exception("Enhanced output detached");
            var image = window.Enhanced.View.Source as BitmapSource;
            if (image?.PixelWidth != 2560 || image.PixelHeight != 1440) throw new Exception("Unexpected 2x dimensions");
            var pixel = new int[1];
            image.CopyPixels(new Int32Rect(1400, 720, 1, 1), pixel, 4, 0);
            if ((pixel[0] & 0xffffff) == 0) throw new Exception("Empty enhanced frame");
            if (Math.Abs(window.Timeline.Value - at) > 1600) throw new Exception("Position lost when enabling upscale");
            var clock = System.Diagnostics.Stopwatch.StartNew();
            var count = window.Enhanced.Presented;
            Click(window.PlayButton);
            await Until(() => window.Enhanced?.Presented >= count + 48, "2x sustained playback");
            double fps = (window.Enhanced.Presented - count) / clock.Elapsed.TotalSeconds;
            Console.WriteLine($"Enhanced 1280x720 -> 2560x1440 at {fps:0.0} fps, last frame processing {window.Enhanced.LastProcessingMs:0.0}ms.");
            var position = window.Timeline.Value;
            Click(window.MoreButton);
            Choose("画面与画质");
            Capture(window.Overlay, "enhanced");
            Choose("恢复原画");
            await Until(() => window.Enhanced == null && window.Video.MediaPlayer?.Time >= position - 900 &&
                window.Video.MediaPlayer.State == VLCState.Playing, "native output restored");
            await Until(() => window.Video.MediaPlayer?.Time > position + 850, "restored native frames");
            Click(window.MoreButton);
            Choose("画面与画质");
            Choose("2× 画面增强");
            await Until(() => window.Enhanced?.Presented > 8 && window.PlayButton.IsEnabled, "enhance on playing");
            var miniAt = window.Timeline.Value;
            Click(window.MiniButton);
            await Until(() => window.Enhanced == null && window.Topmost && window.Video.MediaPlayer?.Time > miniAt + 500,
                "mini automatically restores native output");
            Click(window.MiniButton);
            Click(window.MoreButton);
            Choose("共享与外部播放");
            if (window.Options.Children.OfType<Button>().Count() != 3) throw new Exception("Missing sharing option");
            Capture(window.Overlay, "sharing");
            Console.WriteLine("Enhanced playback, native output and mini window fallback passed.");
        }
        finally { window.Close(); }
    }
}
