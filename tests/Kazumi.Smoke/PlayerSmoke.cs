using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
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

    internal static void Capture(FrameworkElement element, string name)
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

    internal static async Task CheckFallback(Window owner, string root, string sample)
    {
        var entry = new Entry(new Show(-50, "测试回退"));
        entry.Bind([new(1, "本机样片", sample)], "有效");
        entry.Bind([new(1, "缺失文件", sample + ".missing")], "无效");
        if (entry.Current!.Source == sample) throw new Exception("Expected missing preferred file");
        var player = new PlayerWindow(entry, entry.Current, new Library { Online = false }, () => {})
            { Owner = owner, ShowInTaskbar = false, DataRoot = root };
        var watch = System.Diagnostics.Stopwatch.StartNew();
        try
        {
            player.Show();
            while (entry.Current.Source != sample || !player.PlayButton.IsEnabled || !(player.Video.MediaPlayer?.Time >= 750))
            {
                if (watch.Elapsed > TimeSpan.FromSeconds(8))
                    throw new Exception($"Fallback failed: selected={entry.Current.Source == sample}, " +
                        $"state={player.Video.MediaPlayer?.State}, time={player.Video.MediaPlayer?.Time}");
                await Task.Delay(80);
            }
        }
        finally { player.Close(); }
        if (entry.Current.Source != sample || entry.Current.Position < 500)
            throw new Exception($"Fallback progress missing after close: {entry.Current.Position}");
        Console.WriteLine($"Missing source fallback: {watch.ElapsedMilliseconds} ms to saved {entry.Current.Position} ms.");
    }

    internal static async Task Run(Window owner, string root, string sample)
    {
        string copy = Path.Combine(root, "alternate.mp4");
        File.Copy(sample, copy, true);
        var library = new Library { Online = false, Resume = false, MaxStreamHeight = 720, DefaultSpeed = 1.25f };
        var work = new Entry(new Show(-100, "画面与字幕测试")) { IntroSeconds = 3 };
        work.Bind([new(1, "第 1 集", copy)], "副本");
        work.Bind([new(1, "第 1 集", sample)], "主片");
        var receiver = new ConsentReceiver();
        using var transport = new System.Net.Http.HttpClient(receiver);
        var window = new PlayerWindow(work, work.Current!, library, () => {})
        {
            DataRoot = root, Owner = owner, ShowInTaskbar = false,
            RendererTransport = new RendererClient(transport, (_, _) => throw new Exception("Unexpected DNS request"))
        };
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
            if (work.Current!.Position < 3000 || !work.Current.Updated.HasValue) throw new Exception("No immediate pause checkpoint");
            var pausedAt = work.Current.Updated;
            await Task.Delay(400);
            if (work.Current.Updated != pausedAt) throw new Exception("Repeated pause write");
            var before = window.Video.MediaPlayer!.Time;
            Click(window.SourceButton);
            await Until(() => window.Options.Children.OfType<Button>().Any(b => b.IsVisible &&
                (b.ToolTip as string)?.StartsWith("alternate.mp4") == true), "decodable local alternative");
            if (window.Video.MediaPlayer?.State != VLCState.Paused || work.Current!.Source != sample)
                throw new Exception("Checking a local alternative interrupted the original session");
            Choose("alternate.mp4");
            await Until(() => work.Current!.Source == copy && window.Video.MediaPlayer?.State == VLCState.Paused, "reopen paused");
            await Task.Delay(900);
            var after = window.Video.MediaPlayer!.Time;
            if (Math.Abs(before - after) > 320) throw new Exception($"Position changed {before} -> {after}");
            window.Sources.AddTrial(new PlaySource("https://preview.invalid/ep.mp4?token=hidden", ""),
                new SourcePerformance(.6, 11_000_000, 2_000_000), "已出画");
            Click(window.MoreButton);
            Choose("查看试播结果");
            var report = string.Join(" ", window.Options.Children.OfType<TextBlock>().Select(t => t.Text));
            if (!report.Contains("Mbps") || !report.Contains("preview.invalid") || report.Contains("token") || report.Contains("hidden"))
                throw new Exception("Trial statistics or address privacy");
            Capture(window.Overlay, "trial-preview");
            Choose("返回播放");
            await receiver.Check(window, Click, Choose, Capture);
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
            DesktopFrameSmoke.CheckOutline(window, window.WindowEdge);
            Click(window.FullButton);
            await Task.Delay(210);
            if (window.WindowState != WindowState.Maximized || window.WindowEdge.IsVisible)
                throw new Exception("Fullscreen contains a frame");
            Click(window.FullButton);
            await Task.Delay(210);
            DesktopFrameSmoke.CheckOutline(window, window.WindowEdge);
            var normal = DesktopPlacement.Current(window);
            Click(window.MiniButton);
            await Task.Delay(180);
            DesktopFrameSmoke.CheckOutline(window, window.WindowEdge);
            var mini = DesktopPlacement.Current(window);
            if (!window.Topmost || mini.Inside(DesktopPlacement.Work(mini)) != mini ||
                Math.Abs(mini.Width * 96d / mini.Dpi - 464) > 1 || Math.Abs(mini.Height * 96d / mini.Dpi - 261) > 1)
                throw new Exception($"PiP bounds {mini}");
            Click(window.MiniButton);
            await Task.Delay(180);
            DesktopFrameSmoke.CheckOutline(window, window.WindowEdge);
            var restored = DesktopPlacement.Current(window);
            if (normal.Inside(DesktopPlacement.Work(normal)) != restored)
                throw new Exception($"Restore bounds {normal} -> {mini} -> {restored}");
            Console.WriteLine($"Physical bounds at {normal.Dpi} DPI {normal.Width}x{normal.Height} -> {mini.Width}x{mini.Height} -> {restored.Width}x{restored.Height}.");
            // Keep the user's physical pointer outside the synthetic touch sequence.
            window.Left = SystemParameters.VirtualScreenLeft - window.Width - 120;
            try
            {
                await Task.Delay(250);
                await TouchSmoke.Run(window, library);
            }
            finally { DesktopPlacement.Restore(window, normal); }
            Click(window.PlayButton);
            await Until(() => window.Video.MediaPlayer?.Time > after + 500, "resume");
            Console.WriteLine($"Player switches {before} -> {after} ms paused, crop, PiP, captions, danmaku and resume passed.");
            Click(window.MoreButton);
            Choose("画面与画质");
            var hint = string.Join(" | ", window.Options.Children.OfType<Button>().Select(c => c.ToolTip));
            if (hint.Contains("360p")) throw new Exception("Adaptive stream menu on local MP4");
            Console.WriteLine("Enhancement eligibility: " + hint);
            var overlay = (HwndSource)PresentationSource.FromVisual(window.Overlay);
            var previousMode = overlay.CompositionTarget.RenderMode;
            if (previousMode != RenderMode.SoftwareOnly || overlay == PresentationSource.FromVisual(window))
                throw new Exception("Expected an independent software-composited video control layer");
            var at = window.Video.MediaPlayer.Time;
            Click(window.PlayButton);
            await Until(() => window.Video.MediaPlayer?.State == VLCState.Paused, "enhancement pause");
            Choose("2× 画面增强");
            await Until(() => window.Enhanced?.Presented > 0 && window.PlayButton.IsEnabled, "2x first output " + hint);
            await Until(() => window.CurrentPlayer?.State == VLCState.Paused, "preserve pause in 2x mode");
            await Task.Delay(600);
            if (overlay.CompositionTarget.RenderMode != RenderMode.SoftwareOnly) throw new Exception("Unexpected enhanced renderer");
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
            var enhanced = window.Enhanced;
            await Until(() => window.CurrentPlayer?.IsPlaying == true, "resume in 2x mode");
            try
            {
                await Until(() => window.Enhanced?.Presented >= count + 48, "2x sustained playback");
            }
            catch
            {
                Console.Error.WriteLine($"Enhanced playback state={window.CurrentPlayer?.State} " +
                    $"active={window.Enhanced == enhanced} failed={enhanced.Failed} " +
                    $"presented={enhanced.Presented - count} last frame={enhanced.LastProcessingMs:0.0}ms");
                throw;
            }
            double fps = (window.Enhanced.Presented - count) / clock.Elapsed.TotalSeconds;
            Console.WriteLine($"Enhanced 1280x720 -> 2560x1440 at {fps:0.0} fps, last frame processing {window.Enhanced.LastProcessingMs:0.0}ms, busy surfaces {window.Enhanced.Skipped}.");
            var position = window.Timeline.Value;
            Click(window.MoreButton);
            Choose("画面与画质");
            Capture(window.Overlay, "enhanced");
            Choose("恢复原画");
            await Until(() => window.Enhanced == null && window.Video.MediaPlayer?.Time >= position - 900 &&
                window.Video.MediaPlayer.State == VLCState.Playing, "native output restored");
            await Until(() => window.Video.MediaPlayer?.Time > position + 850, "restored native frames");
            if (overlay.CompositionTarget.RenderMode != previousMode) throw new Exception("Restore overlay render mode");
            Click(window.MoreButton);
            Choose("画面与画质");
            Choose("2× 画面增强");
            await Until(() => window.Enhanced?.Presented > 8 && window.PlayButton.IsEnabled, "enhance on playing");
            var miniAt = window.Timeline.Value;
            Click(window.MiniButton);
            await Until(() => window.Enhanced == null && window.Topmost && window.Video.MediaPlayer?.Time > miniAt + 500,
                "mini automatically restores native output");
            if (overlay.CompositionTarget.RenderMode != previousMode) throw new Exception("Restore overlay in mini mode");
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
