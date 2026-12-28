using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shell;

namespace Kazumi;

/// <summary>Keep the application's own controls while letting the shell manage the outer frame.</summary>
internal sealed class DesktopFrame
{
    // Keep all native sizes so WPF can use the correct small and large taskbar
    // icons. The rail also draws the full-resolution frame from this same ICO.
    private static readonly Lazy<BitmapFrame> AppIcon = new(() =>
        new IconBitmapDecoder(new Uri("pack://application:,,,/Kazumi;component/Assets/Kazumi.ico"),
            BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames.MaxBy(f => f.PixelWidth)!);

    private const int HitTest = 0x84, Caption = 2, MaxButton = 9;
    private const int NcMove = 0xa0, NcDown = 0xa1, NcDouble = 0xa3, NcLeave = 0x2a2;
    private const int CaptureChanged = 0x215, CancelMode = 0x1f, LeftUp = 0x202, Move = 0x200;
    private const int DarkMode = 20, Corners = 33, Backdrop = 38;
    private readonly Window window;
    private readonly bool player;
    private readonly Border edge;
    private HwndSource? source, overlaySource;
    internal bool Interactive { get; private set; }
    internal event Action<bool>? InteractiveChanged;
    private Button? hover, pressed;
    private Brush? lastBrush;
    internal bool Material { get; private set; }
    internal string MaterialStatus { get; private set; } = "实色";
    internal static string BackgroundLabel(int build,bool enabled,bool effects,bool contrast,bool remote,bool applied)
    {
        if (build < 22000) return "实色  ·  Windows 10";
        if (build < 22621) return "实色  ·  需要 22621 及以上";
        if (!enabled) return "实色  ·  已关闭云母";
        if (contrast) return "实色  ·  高对比度";
        if (remote) return "实色  ·  远程桌面";
        if (!effects) return "实色  ·  透明效果已关闭";
        return applied ? "系统云母" : "实色  ·  系统材质不可用";
    }
    internal static bool Modern => OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000);
    internal static bool SupportsMaterial => OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22621);
    internal static bool AllowMaterial(int build, bool preference, bool effects, bool contrast, bool remote) =>
        build >= 22621 && preference && effects && !contrast && !remote;
    internal static Point ScreenPoint(nint packed) =>
        new(unchecked((short)(long)packed), unchecked((short)((long)packed >> 16)));

    internal Button? Maximize { get; set; }
    internal FrameworkElement? Title { get; set; }
    internal FrameworkElement? RailTitle { get; set; }

    internal DesktopFrame(Window window, Border edge, bool player = false)
    {
        this.window = window;
        this.edge = edge;
        this.player = player;
        window.Icon = AppIcon.Value;
        DesktopPlacement.Attach(window);
        var chrome = (WindowChrome)WindowChrome.GetWindowChrome(window).Clone();
        // Zero glass makes WPF install a clipping region. A thin DWM frame keeps
        // the standard shadow on Windows 10 without changing the square corners.
        chrome.GlassFrameThickness = SupportsMaterial && !player ? WindowChrome.GlassFrameCompleteThickness : new Thickness(1);
        WindowChrome.SetWindowChrome(window, chrome);
        window.StateChanged += (_, _) => UpdateEdge();
        window.DpiChanged += (_, _) => UpdateEdge();
        window.SourceInitialized += (_, _) =>
        {
            source = (HwndSource)PresentationSource.FromVisual(window);
            if (Modern && !player) source.AddHook(Handle);
            source.AddHook(ResizeFrame);
            ApplyFrame();
        };
        window.Closed += (_, _) =>
        {
            if (Modern && !player && source is { IsDisposed: false }) source.RemoveHook(Handle);
            if (source is { IsDisposed: false }) source.RemoveHook(ResizeFrame);
            if (overlaySource is { IsDisposed: false }) overlaySource.RemoveHook(VideoHit);
            source = overlaySource = null;
        };
    }

    // WindowChrome requests WVR_REDRAW even for a one-pixel resize. In the modal
    // size loop our full-client frame can retain the last picture under the new one.
    private nint ResizeFrame(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        switch (message)
        {
            case 0x231: // WM_ENTERSIZEMOVE
            case 0x232: // WM_EXITSIZEMOVE
                Interactive = message == 0x231;
                InteractiveChanged?.Invoke(Interactive);
                break;
            case 0x83 when Interactive && wParam != 0 && window.WindowState == WindowState.Normal:
                if (WindowChrome.GetWindowChrome(window) is { NonClientFrameEdges: NonClientFrameEdges.None })
                    handled = true;
                break;
            case 0x14 when Interactive: // WM_ERASEBKGND, WPF owns the full client
                handled = true;
                return 1;
        }
        return 0;
    }

    // The transparent controls are a second HWND. Forward edge drags to the real
    // resizable owner, so neither a black gutter nor an inset video is necessary.
    internal void AttachVideo(HwndSource host)
    {
        if (host == source || host == overlaySource) return;
        if (overlaySource is { IsDisposed: false }) overlaySource.RemoveHook(VideoHit);
        overlaySource = host;
        host.AddHook(VideoHit);
    }

    private nint VideoHit(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (window.WindowState != WindowState.Normal || window.ResizeMode == ResizeMode.NoResize ||
            source is not { IsDisposed: false }) return 0;
        if (message == HitTest)
        {
            var p = window.PointFromScreen(ScreenPoint(lParam));
            const double zone = 6;
            bool left = p.X < zone, right = p.X >= window.ActualWidth - zone;
            int result = p.Y < zone ? left ? 13 : right ? 14 : 12 :
                p.Y >= window.ActualHeight - zone ? left ? 16 : right ? 17 : 15 :
                left ? 10 : right ? 11 : 0;
            if (result > 0) { handled = true; return result; }
        }
        else if (message is NcDown or NcDouble && (int)wParam is >= 10 and <= 17)
        {
            handled = true;
            return SendMessageW(source.Handle, message, wParam, lParam);
        }
        return 0;
    }

    private void SetClearColor()
    {
        if (source?.CompositionTarget is not { } target) return;
        // Never expose the transparent DWM clear colour while an opaque client grows.
        target.BackgroundColor = player ? Colors.Black : Material ? Colors.Transparent :
            window.Background is SolidColorBrush surface ? surface.Color : SystemColors.WindowColor;
    }

    private bool Set(int key, int value) =>
        source is { IsDisposed: false } && DwmSetWindowAttribute(source.Handle, key, ref value, sizeof(int)) >= 0;

    // The frame is drawn above the client, never inside the video or its hit area.
    // Windows 11 supplies its own outline, including the system corner treatment.
    private void UpdateEdge()
    {
        bool contrast = SystemParameters.HighContrast;
        edge.Visibility = window.WindowState == WindowState.Normal && window.ResizeMode != ResizeMode.NoResize &&
            (!Modern || contrast) ? Visibility.Visible : Visibility.Collapsed;
        var dpi = VisualTreeHelper.GetDpi(window);
        edge.BorderThickness = new(1 / dpi.DpiScaleX, 1 / dpi.DpiScaleY, 1 / dpi.DpiScaleX, 1 / dpi.DpiScaleY);
        edge.BorderBrush = contrast ? SystemColors.WindowTextBrush :
            Design.Ink(player ? "#38FFFFFF" : Design.Dark ? "#2CFFFFFF" : "#24000000");
    }

    internal void ApplyFrame(bool full = false)
    {
        UpdateEdge();
        SetClearColor();
        if (!Modern || source == null) return;
        Set(DarkMode, player || Design.Dark ? 1 : 0);
        Set(Corners, full ? 1 : 2);
    }

    internal void UpdateMaterial(bool enabled)
    {
        ApplyFrame();
        if (player) return;
        int build = Environment.OSVersion.Version.Build;
        if (!SupportsMaterial || source is not { IsDisposed: false })
        {
            MaterialStatus = BackgroundLabel(build,enabled,true,false,false,false);
            return;
        }
        bool effects;
        try { effects = new global::Windows.UI.ViewManagement.UISettings().AdvancedEffectsEnabled; }
        catch (COMException) { effects = false; }
        bool contrast = SystemParameters.HighContrast, remote = SystemParameters.IsRemoteSession;
        bool use = AllowMaterial(build,enabled,effects,contrast,remote);
        Material = Set(Backdrop, use ? 2 : 1) && use;
        MaterialStatus = BackgroundLabel(build,enabled,effects,contrast,remote,Material);
        window.Background = Material ? Brushes.Transparent : Design.Ink(Design.Base);
        SetClearColor();
    }

    internal Brush SidebarBrush => Material
        ? Design.Ink(Design.Dark ? "#5823282D" : "#52F5F6F8") : Design.Ink(Design.RailFill);

    // Always use the live WPF visual tree. This handles fractional DPI, a rebuilt
    // caption, negative monitor coordinates and modal sheets covering the buttons.
    internal int Hit(Point screen)
    {
        if (!window.IsLoaded || !window.IsEnabled || window.WindowState == WindowState.Minimized ||
            window.ResizeMode is ResizeMode.NoResize or ResizeMode.CanMinimize) return 0;
        var point = window.PointFromScreen(screen);
        if (window.WindowState != WindowState.Maximized &&
            (point.Y < 6 || point.X < 6 || point.X >= window.ActualWidth - 6)) return 0;
        for (var node = window.InputHitTest(point) as DependencyObject; node is Visual;
             node = VisualTreeHelper.GetParent(node))
        {
            if (node == Maximize && Maximize.IsEnabled) return MaxButton;
            if (node is ButtonBase or TextBoxBase or Thumb or ComboBox or Slider) return 0;
            if (node == Title || node == RailTitle) return Caption;
        }
        return 0;
    }

    private void Highlight(Button? target)
    {
        if (hover == target) return;
        if (hover != null) hover.Background = lastBrush;
        hover = target;
        if (hover == null) return;
        lastBrush = hover.Background;
        hover.Background = Design.Ink(Design.Selected);
    }

    internal nint Handle(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        switch (message)
        {
            case HitTest:
                int result = Hit(ScreenPoint(lParam));
                if (result != 0) { handled = true; return result; }
                break;
            case NcMove:
                Highlight(wParam == MaxButton ? Maximize : null);
                if (hover != null)
                {
                    var track = new MouseTracking { Size = (uint)Marshal.SizeOf<MouseTracking>(), Flags = 0x12, Window = hwnd };
                    TrackMouseEvent(ref track);
                }
                break;
            case NcLeave:
                Highlight(null);
                break;
            case NcDown or NcDouble when wParam == MaxButton && Maximize != null:
                SetCapture(hwnd);
                if (GetCapture() == hwnd)
                {
                    pressed = Maximize;
                    handled = true;
                }
                break;
            case Move or LeftUp when pressed != null:
                bool over = GetCursorPos(out var cursor) && Hit(new(cursor.X, cursor.Y)) == MaxButton;
                Highlight(over ? pressed : null);
                if (message == LeftUp)
                {
                    bool invoke = over && pressed == Maximize;
                    pressed = null;
                    if (GetCapture() == hwnd) ReleaseCapture();
                    Highlight(null);
                    if (invoke)
                    {
                        if (window.WindowState == WindowState.Maximized) SystemCommands.RestoreWindow(window);
                        else SystemCommands.MaximizeWindow(window);
                    }
                }
                handled = true;
                break;
            case CancelMode or CaptureChanged:
                pressed = null;
                Highlight(null);
                break;
        }
        return 0;
    }

    [StructLayout(LayoutKind.Sequential)] private struct CursorPoint { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct MouseTracking
    {
        public uint Size, Flags;
        public nint Window;
        public uint HoverTime;
    }
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(nint handle, int attribute, ref int value, int bytes);
    [DllImport("user32.dll", ExactSpelling = true)] private static extern nint SendMessageW(nint window, int message, nint wParam, nint lParam);
    [DllImport("user32.dll")] private static extern bool TrackMouseEvent(ref MouseTracking info);
    [DllImport("user32.dll")] private static extern nint SetCapture(nint handle);
    [DllImport("user32.dll")] private static extern nint GetCapture();
    [DllImport("user32.dll")] private static extern bool ReleaseCapture();
    [DllImport("user32.dll")] private static extern bool GetCursorPos(out CursorPoint point);
}
