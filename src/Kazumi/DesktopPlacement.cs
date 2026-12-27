using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace Kazumi;

/// <summary>Positions are physical desktop coordinates, sizes use the destination window DPI.</summary>
internal static class DesktopPlacement
{
    internal readonly record struct Bounds(int X, int Y, int Width, int Height, uint Dpi)
    {
        internal int Right => X + Width;
        internal int Bottom => Y + Height;
        internal Bounds Inside(Bounds work)
        {
            if (work.Width <= 0 || work.Height <= 0) return this;
            int width = Math.Clamp(Width, 1, work.Width), height = Math.Clamp(Height, 1, work.Height);
            return new(Math.Clamp(X, work.X, work.Right - width), Math.Clamp(Y, work.Y, work.Bottom - height),
                width, height, Dpi);
        }

        internal Bounds Mini(Bounds work)
        {
            int gap = Scale(18, Dpi), width = Scale(464, Dpi), height = Scale(261, Dpi);
            int right = Math.Min(Right, work.Right), bottom = Math.Min(Bottom, work.Bottom);
            return new Bounds(right - gap - width, bottom - gap - height, width, height, Dpi).Inside(work);
        }
    }

    private const uint Nearest = 2, NoZOrder = 4, NoActivate = 16, NoCopyBits = 256, NoOwnerZOrder = 512;
    private static int Scale(double value, uint dpi) => (int)Math.Round(value * dpi / 96d);
    private static nint Handle(Window window) => new WindowInteropHelper(window).Handle;

    internal static Bounds Current(Window window)
    {
        var handle = Handle(window);
        uint dpi = GetDpiForWindow(handle);
        if (dpi == 0) dpi = 96;
        if (GetWindowRect(handle, out var r)) return r.AsBounds(dpi);
        var origin = window.PointToScreen(new Point());
        return new((int)origin.X, (int)origin.Y, Scale(window.ActualWidth, dpi), Scale(window.ActualHeight, dpi), dpi);
    }

    internal static Bounds Work(Bounds target)
    {
        var rect = new NativeRect { Left = target.X, Top = target.Y, Right = target.Right, Bottom = target.Bottom };
        var info = new Monitor { Size = (uint)Marshal.SizeOf<Monitor>() };
        return GetMonitorInfoW(MonitorFromRect(ref rect, Nearest), ref info) ? info.Work.AsBounds(target.Dpi) : target;
    }

    private static void Move(Window window, Bounds to)
    {
        if (to.Width < 1 || to.Height < 1) return;
        // WPF and the native video surface both repaint after resizing. Copying old
        // pixels can synchronously wait for a stalled Direct3D surface.
        SetWindowPos(Handle(window), 0, to.X, to.Y, to.Width, to.Height, NoZOrder | NoActivate | NoOwnerZOrder | NoCopyBits);
    }

    internal static void MakeMini(Window window, Bounds from) => Move(window, from.Mini(Work(from)));

    internal static void Restore(Window window, Bounds saved)
    {
        var work = Work(saved);
        Move(window, saved.Inside(work));
        uint dpi = GetDpiForWindow(Handle(window));
        if (dpi == 0 || saved.Dpi == 0 || saved.Dpi == dpi) return;
        // The old monitor may have changed scale or been disconnected while in mini mode.
        var scaled = saved with { Width = (int)Math.Round(saved.Width * (double)dpi / saved.Dpi),
            Height = (int)Math.Round(saved.Height * (double)dpi / saved.Dpi), Dpi = dpi };
        Move(window, scaled.Inside(work));
    }

    internal static void Attach(Window window)
    {
        bool pending = false;
        HwndSource? source = null;
        void Recheck()
        {
            if (pending || !window.IsLoaded) return;
            pending = true;
            window.Dispatcher.InvokeAsync(() =>
            {
                pending = false;
                if (!window.IsLoaded || window.WindowState != WindowState.Normal || Handle(window) == 0) return;
                var rect = Current(window);
                var work = Work(rect);
                // Keep deliberate straddling intact as long as a usable part of the title is reachable.
                int grab = Scale(64, rect.Dpi);
                if (rect.Y >= work.Y && rect.Y < work.Bottom - Scale(30, rect.Dpi) &&
                    rect.X < work.Right - grab && rect.Right > work.X + grab) return;
                Move(window, rect.Inside(work));
            }, DispatcherPriority.Loaded);
        }
        nint Notice(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
        {
            if (message == 0x007e || message == 0x001a && wParam == 0x002f) Recheck();
            return 0;
        }
        window.SourceInitialized += (_, _) =>
        {
            source = (HwndSource)PresentationSource.FromVisual(window);
            source.AddHook(Notice);
        };
        window.Loaded += (_, _) =>
        {
            if (window.WindowStartupLocation != WindowStartupLocation.Manual) Recheck();
        };
        window.DpiChanged += (_, _) => Recheck();
        window.Closed += (_, _) =>
        {
            if (source is { IsDisposed: false }) source.RemoveHook(Notice);
            source = null;
        };
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
        public readonly Bounds AsBounds(uint dpi) => new(Left, Top, Right - Left, Bottom - Top, dpi);
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct Monitor
    {
        public uint Size;
        public NativeRect Area, Work;
        public uint Flags;
    }
    [DllImport("user32.dll")] private static extern nint MonitorFromRect(ref NativeRect rect, uint flags);
    [DllImport("user32.dll", ExactSpelling = true)] private static extern bool GetMonitorInfoW(nint handle, ref Monitor info);
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint hwnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint hwnd, out NativeRect rect);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int cx, int cy, uint flags);
}
