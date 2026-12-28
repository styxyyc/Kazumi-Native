using Kazumi;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;

internal static class WindowEdgeSmoke
{
    // Opt-in visual comparison. Only sample a neutral patch of our own test windows.
    internal static async Task Run(MainWindow main, Action<string> click)
    {
        var work = SystemParameters.WorkArea;
        if (work.Width < 896 || work.Height < 656) throw new Exception("Window frame test needs room around the 760 × 520 view.");
        var backdrop = new Window
        {
            Title = "Kazumi · shadow test", WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.Manual, ShowInTaskbar = false,
            Width = 896, Height = 656, Left = work.Left + (work.Width - 896) / 2, Top = work.Top + (work.Height - 656) / 2,
            Background = Brushes.White, ShowActivated = false, Topmost = true
        };
        main.Width = 760;
        main.Height = 520;
        main.Left = backdrop.Left + 68;
        main.Top = backdrop.Top + 68;
        backdrop.Show();
        main.Owner = backdrop;
        main.Topmost = true;
        try
        {
            click("设置");
            click("通用");
            var reference = new Window
            {
                Title = "Kazumi · frame reference", Background = Brushes.White, WindowStyle = WindowStyle.SingleBorderWindow,
                Owner = main, WindowStartupLocation = WindowStartupLocation.CenterOwner, Width = 780, Height = 540,
                ShowInTaskbar = false, Topmost = true
            };
            reference.Show();
            reference.Activate();
            await Task.Delay(550);
            bool shadows = await Samples(reference, backdrop, "standard window");
            reference.Close();
            main.Activate();
            await Task.Delay(580);
            DesktopFrameSmoke.CheckOutline(main,main.WindowEdge);
            if (!await Samples(main, backdrop, "light") && shadows)
                throw new Exception("The standard window casts a shadow but the main window does not.");
            click("深色");
            backdrop.Background = Design.Ink(Design.Base);
            await Task.Delay(400);
            await Samples(main, backdrop, "dark");
            main.Topmost = backdrop.Topmost = false;
            main.WindowState = WindowState.Maximized;
            await Task.Delay(330);
            DesktopFrameSmoke.CheckOutline(main,main.WindowEdge);
            main.WindowState = WindowState.Normal;
            await Task.Delay(330);
            DesktopFrameSmoke.CheckOutline(main,main.WindowEdge);
            click("浅色");
            click("返回");
        }
        finally
        {
            main.Topmost = false;
            main.Owner = null;
            backdrop.Close();
        }
    }

    private static async Task<bool> Samples(Window window, Window background, string label)
    {
        var rect = DesktopPlacement.Current(window);
        var hwnd = new WindowInteropHelper(window).Handle;
        var under = new WindowInteropHelper(background).Handle;
        bool Exposed() => WindowFromPoint(new(rect.Right - 90, rect.Bottom + 1)) == under &&
            WindowFromPoint(new(rect.Right - 90, rect.Bottom + 50)) == under &&
            WindowFromPoint(new(rect.Right - 90, rect.Bottom + 9)) == under &&
            WindowFromPoint(new(rect.Right - 1, rect.Bottom - 70)) == hwnd;
        for (int i = 0; i < 20 && !Exposed(); i++) await Task.Delay(100);
        var screen = GetDC(0);
        if (screen == 0) throw new Exception("An interactive desktop is required.");
        try
        {
            int Green(int dx, int dy, nint owner)
            {
                var point = new XY(rect.Right + dx, rect.Bottom + dy);
                if (WindowFromPoint(point) != owner) throw new Exception($"Test edge obscured ({label} at {dx}, {dy})");
                uint pixel = GetPixel(screen, point.X, point.Y);
                if (pixel == uint.MaxValue) throw new Exception("Cannot sample test edge");
                return (int)(pixel >> 8) & 255;
            }
            // The native reference has invisible resize margins. Compare outside the
            // entire window rectangle, on the test backdrop, rather than on its frame.
            int near = Green(-90, 1, under), middle = Green(-90, 9, under), far = Green(-90, 50, under);
            if (window is MainWindow main && main.WindowEdge.IsVisible && !SystemParameters.HighContrast)
            {
                if (Math.Abs(Green(-90, -1, hwnd) - Green(-90, -2, hwnd)) < 10 ||
                    Math.Abs(Green(-1, -70, hwnd) - Green(-2, -70, hwnd)) < 10)
                    throw new Exception("Missing single-pixel outline");
            }
            Console.WriteLine($"Bottom shadow at 1 / 9 / 50 px ({label}, {rect.Dpi} DPI): {near} / {middle} / {far}");
            return near < far - 1 && near <= middle && middle <= far;
        }
        finally { ReleaseDC(0, screen); }
    }

    [StructLayout(LayoutKind.Sequential)] private struct XY(int x, int y) { public int X = x, Y = y; }
    [DllImport("user32")] private static extern nint WindowFromPoint(XY point);
    [DllImport("user32")] private static extern nint GetDC(nint handle);
    [DllImport("user32")] private static extern int ReleaseDC(nint handle, nint dc);
    [DllImport("gdi32")] private static extern uint GetPixel(nint dc, int x, int y);
}
