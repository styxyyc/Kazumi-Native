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
        // Check side midpoints, not the transparent corners of the original tile.
        foreach (var index in new[] { n/2, (n-1)*n+n/2, n*n/2, n*n/2+n-1 })
            if (pixels[index*4+3] < 145) throw new Exception($"Excessive transparent gutter in {n}px icon");
        int centre = (n*n/2+n/2)*4;
        if (pixels[centre+2] < 180 || pixels[centre+2] < pixels[centre]+90 || pixels[3] > 90)
            throw new Exception($"Unexpected icon mark at {n}px");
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

    internal static async Task Run(MainWindow main,string output)
    {
        CheckWindow(main);
        if (main.Icon is not BitmapFrame { Decoder: IconBitmapDecoder decoder } || decoder.Frames.Count != 18)
            throw new Exception("Native icon group missing");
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
