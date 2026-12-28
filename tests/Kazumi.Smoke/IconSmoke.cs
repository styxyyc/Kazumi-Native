using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Kazumi;

internal static class IconSmoke
{
    [DllImport("user32.dll", EntryPoint = "SendMessageW")]
    private static extern nint SendMessage(nint window, int message, nint wParam, nint lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "PrivateExtractIconsW")]
    private static extern uint Extract(string path, int index, int cx, int cy, out nint icon, out uint id, uint count, uint flags);
    [DllImport("user32.dll")] private static extern bool DestroyIcon(nint icon);

    private static BitmapSource Read(nint handle)
    {
        if (handle == 0) throw new Exception("No icon returned");
        return Imaging.CreateBitmapSourceFromHIcon(handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
    }

    private static void CheckBounds(BitmapSource image)
    {
        int n = image.PixelWidth;
        if (n != image.PixelHeight || n < 16) throw new Exception("Unexpected Windows icon size");
        var pixels = new byte[n*n*4];
        new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0).CopyPixels(pixels, n*4, 0);
        // Ignore the translucent K when measuring the size of the play button.
        int left = n, top = n, right = -1, bottom = -1;
        for (int y = 0; y < n; y++)
        for (int x = 0; x < n; x++)
        {
            int i = (y * n + x) * 4;
            if (pixels[i+3] < 180) continue;
            if (pixels[i+2] < 140 || pixels[i+2] < pixels[i]+80)
                throw new Exception($"Unexpected tile or border at {n}px ({x},{y}).");
            left = Math.Min(left, x);
            right = Math.Max(right, x);
            top = Math.Min(top, y);
            bottom = Math.Max(bottom, y);
        }
        int Alpha(double x, double y) => pixels[((int)(y*n)*n + (int)(x*n))*4+3];
        // Original 1024-unit art in one 864-unit viewport. If the K and the
        // face are scaled separately, the two arms are cropped or sit too low.
        if (Math.Abs((right-left+1) - n*524/864.0) > 1.6 || Math.Abs((bottom-top+1) - n*585/864.0) > 1.6 ||
            Alpha(.5,.5) < 240 || Alpha(.5,.02) > 24 || Alpha(.5,.98) > 24 ||
            Alpha(.185,.5) is < 45 or > 172 || Alpha(.215,.095) is < 30 or > 172 ||
            Alpha(.215,.905) is < 30 or > 172 || Alpha(.76,.225) is < 30 or > 172 ||
            Alpha(.76,.775) is < 30 or > 172)
            throw new Exception($"Unexpected {n}px icon, mark {right-left+1}x{bottom-top+1}, " +
                $"K {Alpha(.185,.5)}/{Alpha(.215,.095)}/{Alpha(.215,.905)}/{Alpha(.76,.225)}/{Alpha(.76,.775)}.");
        if (n == 256)
        {
            // Samples from Assets/AppIcon.png on all three faces. Coordinates
            // are in the original export, including its 19px/16px outer gutter.
            void Face(int x, int y, int r, int g, int b)
            {
                int i = ((int)(((y - 16) * 4 + 2 - 80) * n / 864.0) * n +
                         (int)(((x - 19) * 4 + 2 - 80) * n / 864.0)) * 4;
                if (Math.Abs(pixels[i+2] - r) > 6 || Math.Abs(pixels[i+1] - g) > 6 || Math.Abs(pixels[i] - b) > 6)
                    throw new Exception($"Brand colour mismatch at ({x},{y})");
            }
            Face(106,96,254,188,87);
            Face(197,143,254,106,49);
            Face(125,195,236,68,37);
        }
        if (n == 36) Console.WriteLine($"Taskbar 36px: solid play mark {right-left+1}x{bottom-top+1}.");
    }

    internal static void CheckWindow(Window window)
    {
        var handle = new WindowInteropHelper(window).Handle;
        foreach (int size in new[] {0,1})
        {
            // WM_GETICON returns a borrowed handle. The window owns both icons.
            var image = Read(SendMessage(handle,0x7f,size,0));
            CheckBounds(image);
            Console.WriteLine($"{window.GetType().Name} WM_GETICON {size}: {image.PixelWidth}px.");
        }
    }

    internal static void CheckExecutable(string path)
    {
        foreach (int size in new[] {16,20,24,32,36,40,48,64,96,128,256})
        {
            if (Extract(path,0,size,size,out var handle,out _,1,0) != 1)
                throw new Exception($"Missing executable icon at {size}px");
            try
            {
                var image = Read(handle);
                if (image.PixelWidth != size) throw new Exception($"Wrong executable icon for {size}px");
                CheckBounds(image);
            }
            finally { DestroyIcon(handle); }
        }
        Console.WriteLine("Windows extracted 11 icon sizes from the packaged executable.");
    }

    // Line up the mark at the same scale first, then compare the two real
    // taskbar sizes. Extract reads old resources without starting the application.
    private static void Compare(string previous, IconBitmapDecoder next, string output)
    {
        BitmapSource Old(int size)
        {
            if (Extract(Path.GetFullPath(previous), 0, size, size, out var handle, out _, 1, 0) != 1)
                throw new Exception("Missing previous executable icon");
            try { return Read(handle); }
            finally { DestroyIcon(handle); }
        }
        BitmapSource Frame(int size) => next.Frames.Single(f => f.PixelWidth == size);
        var visual = new DrawingVisual();
        RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.HighQuality);
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(Brushes.White, null, new Rect(0,0,828,360));
            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(237,237,237)), null, new Rect(0,40,828,160));
            dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(35,35,38)), null, new Rect(0,200,828,160));
            void Column(int x, string name, BitmapSource image, int size)
            {
                var title = new FormattedText(name, System.Globalization.CultureInfo.CurrentUICulture,
                    FlowDirection.LeftToRight, new Typeface("Microsoft YaHei UI"), 14, Brushes.Black, 1.0);
                dc.DrawText(title, new Point(Math.Round(x - title.Width / 2), 10));
                foreach (int y in new[] { 120,280 })
                    dc.DrawImage(image,new Rect(x-size/2,y-size/2,size,size));
            }
            Column(92, "原图", Old(128), 128);
            Column(251, "等比例透明前景", Frame(256), 108);
            Column(406, "旧版 36 px", Old(36), 36);
            Column(531, "新版 36 px", Frame(36), 36);
            Column(635, "32 px", Frame(32), 32);
            Column(711, "24 px", Frame(24), 24);
            Column(784, "16 px", Frame(16), 16);
        }
        var result = new RenderTargetBitmap(828,360,96,96,PixelFormats.Pbgra32);
        result.Render(visual);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(result));
        using var file = File.Create(Path.Combine(output,"taskbar-comparison.png"));
        encoder.Save(file);
    }

    internal static async Task Run(MainWindow main,string output,string? previous)
    {
        if (main.Icon is not BitmapFrame { Decoder: IconBitmapDecoder decoder } || decoder.Frames.Count != 18)
            throw new Exception("Native icon group missing");
        if (previous != null) Compare(previous,decoder,output);
        CheckWindow(main);
        foreach (var frame in decoder.Frames) CheckBounds(frame);
        foreach (int width in new[] {1180, 810})
        {
            main.Width = width;
            await Task.Delay(420);
            main.UpdateLayout();
            if (!main.Mark.IsVisible || Math.Abs(main.Mark.ActualHeight-32)>0.5 ||
                Math.Abs(main.Mark.ActualWidth-32)>0.5 || main.Mark.Source.Width < 128)
                throw new Exception("Incorrect rail mark size");
            double x = main.Mark.TranslatePoint(default,main.Sidebar).X;
            double centre = main.Mark.TranslatePoint(new(16,16),main.RailHeader).X;
            Console.WriteLine($"Rail {width}, sidebar {main.Sidebar.ActualWidth}, x {x:F2}, header {main.RailHeader.ActualWidth}, mark centre {centre:F2}.");
            if (x < 1 || x + main.Mark.ActualWidth >= main.Sidebar.ActualWidth ||
                width == 810 && Math.Abs(centre - main.RailHeader.ActualWidth/2) > 0.55)
                throw new Exception("Misaligned rail mark");
            var dpi = VisualTreeHelper.GetDpi(main);
            var capture = new RenderTargetBitmap((int)Math.Round(main.Sidebar.ActualWidth * dpi.DpiScaleX),
                (int)(160 * dpi.DpiScaleY), dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
            capture.Render(main.Sidebar);
            var png = new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(capture));
            using var file = File.Create(Path.Combine(output, $"icon-{width}.png"));
            png.Save(file);
        }
        Console.WriteLine("Verified all icon frames, wide and compact rail sizes and alignment.");
    }
}
