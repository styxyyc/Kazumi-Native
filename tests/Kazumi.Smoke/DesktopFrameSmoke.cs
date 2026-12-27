using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Shell;
using Kazumi;
using Kazumi.Core;

internal static class DesktopFrameSmoke
{
    [DllImport("user32.dll", EntryPoint = "SendMessageW")]
    private static extern nint SendMessage(nint handle, uint message, nint wParam, nint lParam);

    private static nint Pack(double x, double y) =>
        (nint)unchecked(((int)Math.Round(x) & 65535) | ((int)Math.Round(y) << 16));

    private static Point Center(FrameworkElement e) => e.PointToScreen(new(e.ActualWidth/2, e.ActualHeight/2));

    private static void Check(Window window, DesktopFrame? frame, Button maximize, Action<Func<Point,int>>? extra)
    {
        var source = (HwndSource)PresentationSource.FromVisual(window);
        if (!DesktopFrame.Modern)
        {
            // Exercise the extra Windows 11 hook on the Windows 10 test machine only.
            frame ??= new DesktopFrame(window) { Maximize = maximize };
            source.AddHook(frame.Handle);
        }
        int Hit(Point screen) => (int)SendMessage(source.Handle, 0x84, 0, Pack(screen.X, screen.Y));
        try
        {
            int target = Hit(Center(maximize));
            if (target != 9) throw new Exception($"Expected HTMAXBUTTON, got {target} on {window.Title}");
            extra?.Invoke(Hit);
        }
        finally
        {
            if (!DesktopFrame.Modern) source.RemoveHook(frame!.Handle);
        }
    }

    internal static void Settings(Window window, Button? button) =>
        Check(window, null, button ?? throw new Exception("Missing maximize button in settings"), null);

    internal static void Run(MainWindow main)
    {
        int placements = 0;
        foreach (uint dpi in new uint[] { 96, 120, 144, 192, 240 })
        foreach (int x in new[] { -3840, 0, 1440 })
        foreach (int y in new[] { -2160, 0, 300 })
        foreach (int offset in new[] { -500, 0, 1320, 1950, 2500 })
        {
            var area = new DesktopPlacement.Bounds(x, y, 1920, 1032, dpi);
            var outer = new DesktopPlacement.Bounds(x + offset, y + offset/2, 1420, 750, dpi);
            var mini = outer.Mini(area);
            if (mini.X < x || mini.Right > area.Right || mini.Y < y || mini.Bottom > area.Bottom ||
                Math.Abs(mini.Width * 96d / dpi - 464) > 1 || Math.Abs(mini.Height * 96d / dpi - 261) > 1 ||
                mini.Inside(area) != mini || outer.Inside(area).Inside(area) != outer.Inside(area))
                throw new Exception("Mixed DPI placement");
            ++placements;
        }
        Console.WriteLine($"Checked {placements} virtual monitor, scale and placement combinations.");
        if (!DesktopFrame.AllowMaterial(22621, true, true, false, false) ||
            DesktopFrame.AllowMaterial(22000, true, true, false, false) ||
            DesktopFrame.AllowMaterial(22631, false, true, false, false) ||
            DesktopFrame.AllowMaterial(22631, true, false, false, false) ||
            DesktopFrame.AllowMaterial(22631, true, true, true, false) ||
            DesktopFrame.AllowMaterial(22631, true, true, false, true) ||
            !new Library().SystemMaterial || (!DesktopFrame.SupportsMaterial && main.Desktop.Material))
            throw new Exception("Unexpected system material fallback");
        if (DesktopFrame.BackgroundLabel(19045,true,true,false,false,false) != "实色  ·  Windows 10" ||
            DesktopFrame.BackgroundLabel(22631,true,true,false,false,true) != "系统云母" ||
            !DesktopFrame.BackgroundLabel(22631,true,true,true,false,false).Contains("高对比度") ||
            !DesktopFrame.BackgroundLabel(22631,true,true,false,true,false).Contains("远程桌面") ||
            !DesktopFrame.BackgroundLabel(22631,false,true,false,false,false).Contains("已关闭云母") ||
            !DesktopFrame.BackgroundLabel(22631,true,false,false,false,false).Contains("透明效果") ||
            !DesktopFrame.BackgroundLabel(22631,true,true,false,false,false).Contains("不可用"))
            throw new Exception("Window material diagnostics");
        if (DesktopFrame.ScreenPoint(Pack(-2457,-135)) != new Point(-2457,-135) ||
            DesktopFrame.ScreenPoint(Pack(-1200,456)) != new Point(-1200,456))
            throw new Exception("Signed screen coordinates");
        if (!DesktopFrame.Modern && WindowChrome.GetWindowChrome(main).GlassFrameThickness != new Thickness(0))
            throw new Exception("Glass on Windows 10");
        main.UpdateLayout();
        var maximize = main.Desktop.Maximize ?? throw new Exception("Missing maximize button");
        Check(main, main.Desktop, maximize, hit =>
        {
            if (hit(Center((Button)main.Windows.Children[0])) == 9 ||
                hit(Center((Button)main.Windows.Children[2])) == 9)
                throw new Exception("Sibling system buttons have the wrong role");
            if (hit(Center(main.Bar)) != 2 || hit(Center(main.RailHeader)) != 2)
                throw new Exception("Empty title bar not draggable");
            if (hit(main.PointToScreen(new(main.ActualWidth/2, 2))) is 2 or 9)
                throw new Exception("Top resize border blocked");
            var before = main.Shade.Visibility;
            try
            {
                main.Shade.Visibility = Visibility.Visible;
                main.UpdateLayout();
                if (hit(Center(maximize)) == 9) throw new Exception("Hit through a dialog");
            }
            finally { main.Shade.Visibility = before; }
        });
    }
}
