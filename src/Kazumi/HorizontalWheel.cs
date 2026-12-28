using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;

namespace Kazumi;

public partial class MainWindow
{
    // A horizontal ScrollViewer normally marks every wheel message handled,
    // even with vertical scrolling disabled. Let ordinary events bubble to
    // the page so WPF keeps its system wheel distance and keyboard behavior.
    private sealed class ShelfScroller : ScrollViewer
    {
        protected override void OnMouseWheel(MouseWheelEventArgs e)
        {
            if (!e.Handled && Keyboard.Modifiers.HasFlag(ModifierKeys.Shift))
                e.Handled = ScrollHorizontal(this,-e.Delta);
        }
    }

    private HwndSource? windowSource;
    private void AttachHorizontalWheel()
    {
        SourceInitialized += (_, _) =>
        {
            windowSource = PresentationSource.FromVisual(this) as HwndSource;
            windowSource?.AddHook(HorizontalWheel);
        };
        Closed += (_, _) => windowSource?.RemoveHook(HorizontalWheel);
    }

    private IntPtr HorizontalWheel(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        const int WmMouseHWheel = 0x020E;
        if (message != WmMouseHWheel || Shade.IsVisible || !IsLoaded) return IntPtr.Zero;
        long packed = lParam.ToInt64();
        var screen = new Point(unchecked((short)packed), unchecked((short)(packed >> 16)));
        if (InputHitTest(PointFromScreen(screen)) is DependencyObject hit)
            handled = ScrollHorizontal(hit, unchecked((short)(wParam.ToInt64() >> 16)));
        return IntPtr.Zero;
    }

    internal static bool ScrollHorizontal(DependencyObject hit, int delta)
    {
        if (delta == 0) return false;
        for (DependencyObject? p = hit; p is Visual; p = VisualTreeHelper.GetParent(p))
        {
            if (p is not ScrollViewer { PanningMode: PanningMode.HorizontalOnly, ScrollableWidth: > 0 } shelf) continue;
            shelf.ScrollToHorizontalOffset(Math.Clamp(shelf.HorizontalOffset + delta, 0, shelf.ScrollableWidth));
            return true;
        }
        return false;
    }
}
